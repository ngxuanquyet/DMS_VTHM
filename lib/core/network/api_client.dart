import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_constants.dart';
import '../errors/app_exceptions.dart';
import 'api_logger_interceptor.dart';
import 'connectivity_provider.dart';
import 'outlet_contract.dart';
import 'refresh_outcome.dart';

import '../services/anti_fraud_service.dart';
import '../services/error_tracker_service.dart';

final dioProvider = Provider<Dio>((ref) {
  final dio = Dio(
    BaseOptions(
      baseUrl: AppConstants.baseUrl,
      connectTimeout: const Duration(milliseconds: AppConstants.connectTimeout),
      receiveTimeout: const Duration(milliseconds: AppConstants.receiveTimeout),
      headers: {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        AppConstants.headerClientKey: AppConstants.headerClientValue,
      },
    ),
  );

  dio.interceptors.addAll([
    AuthInterceptor(dio),
    ServerTimeInterceptor(),
    // CHỈ bản debug: log dựng lại TOÀN BỘ nội dung trả về thành chữ trên luồng giao diện (đồng bộ hàng MB ⇒ giật), và lệnh cURL
    // mang nguyên token đăng nhập — không được in ra log máy của nhân viên.
    if (kDebugMode) AppApiLoggerInterceptor(),
  ]);

  // Lỗi app gửi về máy chủ (thay Telegram, 26/10/2026). Gọi thẳng `dio`, KHÔNG qua `ApiClient`: lỗi của chính lời gọi
  // này không được đi vào `trackDioError` — gửi hỏng sinh lỗi mới để gửi là vòng lặp không dừng.
  ErrorTrackerService.instance.attachUploader((errors) async {
    final res = await dio.post('/dms/client-errors', data: {'errors': errors});
    final data = res.data is Map ? res.data['data'] : null;
    final refs = data is Map ? data['refs'] : null;
    return refs is List ? refs.map((e) => e.toString()).toList() : <String>[];
  });

  return dio;
});

/// Interceptor ghi nhận mốc thời gian máy chủ từ HTTP Header Date
class ServerTimeInterceptor extends Interceptor {
  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    _captureServerDate(response.headers);
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    if (err.response != null) {
      _captureServerDate(err.response!.headers);
    }
    handler.next(err);
  }

  void _captureServerDate(Headers headers) {
    final dateStr = headers.value('date') ?? headers.value('Date');
    if (dateStr != null && dateStr.isNotEmpty) {
      try {
        final serverDate = HttpDate.parse(dateStr);
        AntiFraudService.recordServerTime(serverDate);
      } catch (_) {}
    }
  }
}

/// Phản hồi "tài khoản bị thu quyền app DMS" (spec 15/10/2026): mã DMS_APP_FORBIDDEN, hoặc 403 kèm câu của máy chủ — MỘT
/// luật cho cả làm mới phiên lẫn ánh xạ lỗi thường.
bool isDmsForbiddenResponse(int? status, String? code, String? message) =>
    code == 'DMS_APP_FORBIDDEN' || (status == 403 && (message?.contains('chưa được cấp quyền dùng app DMS') ?? false));

class AuthInterceptor extends QueuedInterceptor {
  final Dio dio;

  /// Gọi khi máy chủ TỪ CHỐI phiên làm mới (phiên đã xoá) — để màn hình về đăng nhập thay vì mọi thao tác trực tuyến báo
  /// 401 mãi (#24698 vòng 3). AuthViewModel gắn. [message] = lý do hiện ở màn đăng nhập (null ⇒ "hết phiên"); bị thu quyền
  /// app cũng phải về đăng nhập — phiên đã xoá, ở lại thì lượt chấm sau 401 xếp hàng và báo "Đã ghi nhận" oan (vòng 6).
  static void Function([String? message])? onSessionRejected;

  static void _notifySessionRejected([String? message]) {
    try {
      onSessionRejected?.call(message);
    } catch (e) {
      debugPrint('[AuthInterceptor] Không báo được phiên bị từ chối: $e');
    }
  }

  /// Gọi khi máy chủ trả 403 [passwordChangeRequiredCode] (quản trị đặt lại mật khẩu) — AuthViewModel gắn để hiện màn đổi
  /// mật khẩu bắt buộc từ BẤT KỲ lời gọi nào (phiên khôi phục từ máy không gọi lại `/auth/me`, #25831).
  static void Function()? onPasswordChangeRequired;

  static void _notifyPasswordChangeRequired() {
    try {
      onPasswordChangeRequired?.call();
    } catch (e) {
      debugPrint('[AuthInterceptor] Không báo được buộc đổi mật khẩu: $e');
    }
  }

  /// Dio gọi `/auth/refresh` — mặc định dựng mới mỗi lần; test truyền bản có adapter giả.
  final Dio Function() _refreshDio;

  AuthInterceptor(this.dio, {Dio Function()? refreshDio}) : _refreshDio = refreshDio ?? _defaultRefreshDio;

  // Có trần thời gian: AuthInterceptor là QueuedInterceptor — lượt làm mới treo (rớt sóng giữa chừng) thì MỌI lỗi sau đó
  // xếp hàng chờ theo, lượt đồng bộ kẹt `_isSyncing` tới khi tắt app (rà soát vòng 7 #24698).
  static Dio _defaultRefreshDio() => Dio(
        BaseOptions(
          baseUrl: AppConstants.baseUrl,
          connectTimeout: const Duration(milliseconds: AppConstants.connectTimeout),
          receiveTimeout: const Duration(milliseconds: AppConstants.receiveTimeout),
          sendTimeout: const Duration(milliseconds: AppConstants.receiveTimeout),
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            AppConstants.headerClientKey: AppConstants.headerClientValue,
          },
        ),
      );

  @override
  void onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    // Luôn gửi header X-Client: dms-app theo spec 15/10/2026
    options.headers[AppConstants.headerClientKey] = AppConstants.headerClientValue;
    // Hợp đồng điểm bán mới (One #25946): nhận/gửi tên `outlet_*` + báo số build để máy chủ đo ai còn bản cũ.
    options.headers[OutletContract.header] = '1';
    if (AppConstants.buildNumber.isNotEmpty) options.headers[OutletContract.buildHeader] = AppConstants.buildNumber;

    // Only attach bearer token if not calling login or refresh
    if (!options.path.contains('/auth/login') &&
        !options.path.contains('/auth/refresh')) {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString(AppConstants.keyAccessToken) ??
          prefs.getString(AppConstants.keyAuthToken);
      if (token != null && token.isNotEmpty) {
        options.headers['Authorization'] = 'Bearer $token';
      }
    }
    handler.next(options);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    final statusCode = err.response?.statusCode;
    final path = err.requestOptions.path;

    final errBody = err.response?.data;
    if (statusCode == 403 && errBody is Map && errBody['code'] == passwordChangeRequiredCode) {
      _notifyPasswordChangeRequired();
    }

    // Trigger token refresh on 401 if not an auth endpoint
    if (statusCode == 401 &&
        !path.contains('/auth/login') &&
        !path.contains('/auth/refresh')) {
      final prefs = await SharedPreferences.getInstance();
      final refreshToken = prefs.getString(AppConstants.keyRefreshToken);

      if (refreshToken != null && refreshToken.isNotEmpty) {
        final refreshDio = _refreshDio();
        Response<dynamic> refreshRes;
        try {
          try {
            refreshRes = await refreshDio.post(
              '/auth/refresh',
              data: {'refresh_token': refreshToken},
            );
          } on DioException catch (e) {
            // Hết giờ CHỜ PHẢN HỒI: server có thể đã xoay token xong mà app không nhận ⇒ token cũ chỉ còn dùng được trong cửa
            // replay (mặc định 60 s); để tới lần thử sau là 401, bị đăng xuất. Gửi lại NGAY một lần (#24698 vòng 8).
            if (e.type != DioExceptionType.receiveTimeout) rethrow;
            refreshRes = await refreshDio.post(
              '/auth/refresh',
              data: {'refresh_token': refreshToken},
            );
          }
        } on DioException catch (refreshErr) {
          final refreshStatus = refreshErr.response?.statusCode;
          // Mất mạng / quá giờ / quá tải / máy chủ lỗi lúc xin phiên mới ⇒ phiên CHƯA chắc đã hết: GIỮ phiên, trả lỗi
          // tạm cho nơi gọi để hàng đợi thử lại. Bản cũ xoá phiên ở MỌI lỗi ⇒ sóng chập là bị đăng xuất, cả lô 401.
          // Trang 4xx KHÔNG phải JSON của API (Traefik 404 lúc nạp lại ingress, 403 HTML của WAF, 413/400 của proxy) cũng là
          // lỗi tạm — không phải máy chủ từ chối phiên; xoá phiên là bắt nhân viên đăng nhập lại giữa điểm bán (rà soát
          // 05/12/2026; đường hàng đợi đã cùng luật từ #25874).
          if (refreshStatus == null ||
              refreshStatus >= 500 ||
              refreshStatus == 408 ||
              refreshStatus == 429 ||
              nonApiErrorCode(refreshStatus, refreshErr.response?.data) != null) {
            return handler.reject(
              DioException(
                requestOptions: err.requestOptions,
                response: refreshErr.response,
                type: refreshErr.type,
                error: refreshErr.error,
                message: refreshErr.message,
              ),
            );
          }

          final resData = refreshErr.response?.data;
          final errCode = resData is Map ? resData['code']?.toString() : null;
          // Bị thu quyền app CHỈ khi server nói đúng mã (AuthController luôn gửi) — 403 trang HTML của proxy/WAF không phải
          // thu quyền: coi là phiên bị từ chối thường (chấm công vẫn xếp hàng, không báo "chưa được cấp quyền") (#24698 vòng 6).
          final serverMsg = resData is Map ? resData['message']?.toString() : null;
          final isDmsForbidden = isDmsForbiddenResponse(refreshStatus, errCode, serverMsg);
          final msg = serverMsg ?? const DmsAppForbiddenException().message;

          // Máy chủ TỪ CHỐI phiên làm mới (4xx) -> Clear session, về đăng nhập (bị thu quyền: kèm đúng lý do).
          await _clearSession(prefs);
          _notifySessionRejected(isDmsForbidden ? msg : null);

          if (isDmsForbidden) {
            return handler.reject(
              DioException(
                requestOptions: err.requestOptions,
                response: refreshErr.response,
                type: DioExceptionType.badResponse,
                error: DmsAppForbiddenException(msg),
              ),
            );
          }
          return handler.next(err);
        } catch (_) {
          // Lỗi không phải HTTP (không dựng được yêu cầu) — giữ phiên, trả lỗi gốc.
          return handler.next(err);
        }

        if (refreshRes.statusCode == 200 && refreshRes.data is Map && refreshRes.data['success'] == true) {
          final data = refreshRes.data['data'];
          final newAccessToken = data is Map ? data['access_token']?.toString() : null;
          final newRefreshToken = data is Map ? data['refresh_token']?.toString() : null;

          if (newAccessToken != null) {
            await prefs.setString(AppConstants.keyAccessToken, newAccessToken);
            await prefs.setString(AppConstants.keyAuthToken, newAccessToken);
          }
          if (newRefreshToken != null) {
            await prefs.setString(AppConstants.keyRefreshToken, newRefreshToken);
          }

          // Retry original request with new token. Lỗi của LẦN GỬI LẠI (422 nghiệp vụ, 5xx, mất mạng) là lỗi của
          // chính yêu cầu đó — trả nguyên cho nơi gọi, KHÔNG phải lý do xoá phiên vừa làm mới xong.
          final opts = err.requestOptions;
          if (newAccessToken != null) {
            opts.headers['Authorization'] = 'Bearer $newAccessToken';
          }
          // Gói tải ảnh đã gửi một lần thì không gửi lại được — phải nhân bản.
          final body = opts.data;
          if (body is FormData) opts.data = body.clone();
          // Gửi lại qua Dio KHÔNG mang interceptor này: lỗi của lần gửi lại đi vào `onError` của QueuedInterceptor — xếp
          // hàng sau chính lượt đang chờ ở đây ⇒ treo vĩnh viễn (lô đồng bộ kẹt `_isSyncing`, nút bấm quay mãi).
          final retryDio = Dio(dio.options)..httpClientAdapter = dio.httpClientAdapter;
          retryDio.interceptors.addAll(dio.interceptors.where((i) => i is! AuthInterceptor));
          try {
            final cloneReq = await retryDio.fetch(opts);
            return handler.resolve(cloneReq);
          } on DioException catch (retryErr) {
            return handler.reject(retryErr);
          }
        }
      }
    }

    handler.next(err);
  }

  /// Xoá phiên đăng nhập đã lưu — CHỈ khi máy chủ từ chối phiên làm mới.
  static Future<void> _clearSession(SharedPreferences prefs) async {
    await prefs.remove(AppConstants.keyAccessToken);
    await prefs.remove(AppConstants.keyAuthToken);
    await prefs.remove(AppConstants.keyRefreshToken);
    await prefs.remove(AppConstants.keyUserData);
  }
}

final apiClientProvider = Provider<ApiClient>((ref) {
  return ApiClient(
    ref.read(dioProvider),
    connectivityNotifier: ref.read(connectivityProvider.notifier),
  );
});

class ApiClient {
  final Dio _dio;
  final ConnectivityNotifier? connectivityNotifier;

  ApiClient(this._dio, {this.connectivityNotifier});

  Future<dynamic> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    try {
      final response = await _dio.get(
        path,
        queryParameters: queryParameters,
        options: options,
      );
      // 200 mà body báo `success: false` cũng là không lấy được dữ liệu.
      RefreshOutcome.record(reachedServer: !(response.data is Map && response.data['success'] == false));
      return response.data;
    } on DioException catch (e) {
      throw _handleDioError(e);
    } catch (e) {
      RefreshOutcome.record(reachedServer: false);
      throw AppException(e.toString());
    }
  }

  /// Thân 2xx của lệnh GHI không phải JSON của API (trang đăng nhập của Wi-Fi công cộng, trang proxy / WAF trả 200 thay
  /// cho API): KHÔNG phải lời của máy chủ ⇒ lỗi tạm [nonApiResponseCode] kèm mã HTTP thật (nơi gọi trực tuyến xếp hàng như
  /// trang proxy 4xx — [isTemporaryServerError]). Coi là thành công thì hàng đợi đánh dấu ảnh / phiếu "đã gửi" rồi xoá tệp —
  /// mất dữ liệu (#25875). Thân rỗng (204) / JSON (object, mảng) / không phải chuỗi là của API.
  static dynamic _apiBody(Response response) {
    final data = response.data;
    // Phản hồi khai là JSON thì Dio đã giải; chuỗi ở đây là chuỗi JSON trần ("ok") — của API.
    final isJson = Transformer.isJsonMimeType(response.headers[Headers.contentTypeHeader]?.first);
    if (data is String && !isJson && data.trim().isNotEmpty) {
      Object? decoded;
      try {
        decoded = jsonDecode(data);
      } catch (_) {}
      if (decoded is! Map && decoded is! List) {
        throw AppException('Máy chủ trả trang không phải của ứng dụng (mạng Wi-Fi có thể đòi đăng nhập hoặc đang bị chặn).',
            response.statusCode, nonApiResponseCode);
      }
      // JSON gửi kèm content-type khác (proxy đổi / bỏ header) ⇒ trả bản đã giải: nơi gọi đọc `is Map` để lấy mã bản ghi.
      return decoded;
    }
    return data;
  }

  Future<dynamic> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    try {
      final response = await _dio.post(
        path,
        data: data,
        queryParameters: queryParameters,
        options: options,
      );
      final body = _apiBody(response);
      // 200 mà body báo `success: false` cũng là không lấy được dữ liệu.
      RefreshOutcome.record(reachedServer: !(body is Map && body['success'] == false));
      return body;
    } on DioException catch (e) {
      throw _handleDioError(e);
    } catch (e) {
      RefreshOutcome.record(reachedServer: false);
      if (e is AppException) rethrow;
      throw AppException(e.toString());
    }
  }

  Future<dynamic> postMultipart(
    String path, {
    required FormData formData,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    try {
      final uploadOptions = (options ?? Options()).copyWith(
        contentType: 'multipart/form-data',
        receiveTimeout:
            options?.receiveTimeout ?? const Duration(milliseconds: AppConstants.uploadReceiveTimeout),
        // Thiếu trần GỬI thì sóng yếu treo lượt tải ảnh nhiều phút, cả hàng đợi đứng sau nó (#24698 nhóm 4).
        sendTimeout: options?.sendTimeout ?? const Duration(milliseconds: AppConstants.uploadSendTimeout),
      );
      final response = await _dio.post(
        path,
        data: formData,
        queryParameters: queryParameters,
        options: uploadOptions,
      );
      final body = _apiBody(response);
      // 200 mà body báo `success: false` cũng là không lấy được dữ liệu.
      RefreshOutcome.record(reachedServer: !(body is Map && body['success'] == false));
      return body;
    } on DioException catch (e) {
      throw _handleDioError(e);
    } catch (e) {
      RefreshOutcome.record(reachedServer: false);
      if (e is AppException) rethrow;
      throw AppException(e.toString());
    }
  }

  Future<dynamic> patch(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    try {
      final response = await _dio.patch(
        path,
        data: data,
        queryParameters: queryParameters,
        options: options,
      );
      final body = _apiBody(response);
      // 200 mà body báo `success: false` cũng là không lấy được dữ liệu.
      RefreshOutcome.record(reachedServer: !(body is Map && body['success'] == false));
      return body;
    } on DioException catch (e) {
      throw _handleDioError(e);
    } catch (e) {
      RefreshOutcome.record(reachedServer: false);
      if (e is AppException) rethrow;
      throw AppException(e.toString());
    }
  }

  Future<dynamic> put(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    try {
      final response = await _dio.put(
        path,
        data: data,
        queryParameters: queryParameters,
        options: options,
      );
      final body = _apiBody(response);
      // 200 mà body báo `success: false` cũng là không lấy được dữ liệu.
      RefreshOutcome.record(reachedServer: !(body is Map && body['success'] == false));
      return body;
    } on DioException catch (e) {
      throw _handleDioError(e);
    } catch (e) {
      RefreshOutcome.record(reachedServer: false);
      if (e is AppException) rethrow;
      throw AppException(e.toString());
    }
  }

  Future<dynamic> delete(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    try {
      final response = await _dio.delete(
        path,
        data: data,
        queryParameters: queryParameters,
        options: options,
      );
      final body = _apiBody(response);
      // 200 mà body báo `success: false` cũng là không lấy được dữ liệu.
      RefreshOutcome.record(reachedServer: !(body is Map && body['success'] == false));
      return body;
    } on DioException catch (e) {
      throw _handleDioError(e);
    } catch (e) {
      RefreshOutcome.record(reachedServer: false);
      if (e is AppException) rethrow;
      throw AppException(e.toString());
    }
  }

  AppException _handleDioError(DioException error) {
    // Lượt làm mới (kéo xuống) cần biết lời gọi có lấy được dữ liệu không — mọi lỗi (mất mạng, quá giờ, 401/403/404, 5xx)
    // đều là KHÔNG.
    RefreshOutcome.record(reachedServer: false);
    // Tự động ghi nhận và sinh mã lỗi Incident Error ID
    final errorRecord = ErrorTrackerService.instance.trackDioError(error);
    final errorId = errorRecord.id;

    if (error.error is DmsAppForbiddenException) {
      final prev = error.error as DmsAppForbiddenException;
      return DmsAppForbiddenException(prev.message, errorId);
    }
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.type == DioExceptionType.connectionError ||
        error.error is SocketException ||
        error.error is HttpException) {
      // Chưa kết nối được (quá giờ kết nối; lỗi mở socket) ⇒ chắc chắn chưa tới server. `connectionError` mang
      // HttpException (dio: "Connection closed before full header was received" — đã gửi trọn request) và các ca quá giờ
      // gửi/nhận thì server có thể đã nhận.
      final neverConnected = error.type == DioExceptionType.connectionTimeout ||
          (error.type == DioExceptionType.connectionError && error.error is! HttpException);
      // CHỈ lỗi chưa kết nối được mới lật cờ "mất mạng" ngay. Quá giờ gửi/nhận, đứt giữa chừng = máy chủ chậm / tải ảnh
      // lớn trên sóng yếu, KHÔNG chắc là mất mạng: lật cờ ở đây thì lô đồng bộ dừng, popup mất mạng nhấp nháy rồi tắt ở lần
      // dò kế tiếp ⇒ chỉ nhờ dò lại thật (rà soát 24/11/2026).
      if (neverConnected) {
        connectivityNotifier?.handleNetworkDisconnection();
      } else {
        connectivityNotifier?.checkConnectivity();
      }
      return neverConnected
          ? NetworkException('Không có kết nối mạng. Vui lòng kiểm tra lại.', errorId)
          : NetworkException.maybeSent('Không có kết nối mạng. Vui lòng kiểm tra lại.', errorId);
    }
    if (error.response != null) {
      final statusCode = error.response?.statusCode;
      final data = error.response?.data;
      final rawCode = data is Map ? data['code']?.toString() : null;
      final errCode = rawCode ?? nonApiErrorCode(statusCode, data) ?? _resolveDefaultCode(statusCode);
      final errData = data is Map && data['data'] is Map ? Map<String, dynamic>.from(data['data'] as Map) : null;
      String? message;
      if (data is Map &&
          data.containsKey('message') &&
          data['message'] != null &&
          data['message'].toString().isNotEmpty) {
        message = data['message'].toString();
      }

      // Xử lý mã lỗi 403 DMS_APP_FORBIDDEN theo spec 15/10/2026
      if (isDmsForbiddenResponse(statusCode, errCode, message)) {
        return DmsAppForbiddenException(
          message ?? 'Tài khoản chưa được cấp quyền dùng app VTHM Đồng hành. Vui lòng liên hệ quản lý.',
          errorId,
        );
      }

      if (statusCode == 401) {
        return ServerException(
          message ?? 'Tên đăng nhập hoặc mật khẩu không đúng hoặc phiên đăng nhập hết hạn.',
          statusCode,
          errCode,
          errorId,
        );
      }

      if (data is Map && data.containsKey('errors') && data['errors'] is Map) {
        final errMap = data['errors'] as Map;
        final errorList = <String>[];
        errMap.forEach((k, v) {
          if (v is List) {
            errorList.add('$k: ${v.join(", ")}');
          } else {
            errorList.add('$k: $v');
          }
        });
        if (errorList.isNotEmpty) {
          final fullMsg = message != null
              ? '$message\n${errorList.join("\n")}'
              : errorList.join('\n');
          return ServerException(fullMsg, statusCode, errCode, errorId, errData);
        }
      }

      if (message != null) {
        return ServerException(message, statusCode, errCode, errorId, errData);
      }
      return ServerException('Lỗi máy chủ ($statusCode)', statusCode, errCode, errorId, errData);
    }
    return ServerException(error.message ?? 'Đã xảy ra lỗi không xác định', null, 'CONNECTION_ERROR', errorId);
  }

  static String? _resolveDefaultCode(int? statusCode) {
    if (statusCode == null) return null;
    switch (statusCode) {
      case 400:
        return 'BAD_REQUEST';
      case 401:
        return 'UNAUTHORIZED';
      case 403:
        return 'FORBIDDEN';
      case 404:
        return 'NOT_FOUND';
      case 422:
        return 'VALIDATION_ERROR';
      case 500:
        return 'SERVER_ERROR';
      case 502:
        return 'BAD_GATEWAY';
      case 503:
        return 'SERVICE_UNAVAILABLE';
      case 504:
        return 'GATEWAY_TIMEOUT';
      default:
        return 'HTTP_$statusCode';
    }
  }
}
