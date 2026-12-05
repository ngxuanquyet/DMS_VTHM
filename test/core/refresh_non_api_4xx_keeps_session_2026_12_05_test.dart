import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/constants/app_constants.dart';
import 'package:vthm_dms/core/network/api_client.dart';

/// Rà soát 05/12/2026 — làm mới phiên gặp trang 4xx KHÔNG phải JSON của API (Traefik 404 lúc deploy, 403 HTML của WAF) ⇒
/// app xoá phiên, nhân viên bị đăng xuất giữa điểm bán. Chỉ xoá phiên khi máy chủ (JSON) từ chối.
class _Adapter implements HttpClientAdapter {
  final (int, String, String) Function(RequestOptions o) handler;
  _Adapter(this.handler);

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<List<int>>? s, Future<void>? c) async {
    final (status, body, type) = handler(o);
    return ResponseBody.fromString(body, status, headers: {
      Headers.contentTypeHeader: [type]
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  Future<(SharedPreferences, int)> run((int, String, String) refreshReply) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConstants.keyAccessToken, 'old');
    await prefs.setString(AppConstants.keyRefreshToken, 'refresh-old');
    var rejected = 0;
    AuthInterceptor.onSessionRejected = ([_]) => rejected++;
    addTearDown(() => AuthInterceptor.onSessionRejected = null);

    final dio = Dio(BaseOptions(baseUrl: 'https://api-app.vthmgroup.vn'))
      ..httpClientAdapter = _Adapter((o) => (401, jsonEncode({'success': false}), Headers.jsonContentType));
    dio.interceptors.add(AuthInterceptor(dio, refreshDio: () => Dio()..httpClientAdapter = _Adapter((_) => refreshReply)));
    try {
      await ApiClient(dio).get('/dms/attendance/config');
    } catch (_) {}
    return (prefs, rejected);
  }

  test('404 trang HTML của Traefik lúc làm mới ⇒ GIỮ phiên, không đăng xuất', () async {
    final (prefs, rejected) = await run((404, '<html><body>404 page not found</body></html>', 'text/html'));
    expect(prefs.getString(AppConstants.keyRefreshToken), 'refresh-old', reason: 'lỗi cũ: xoá phiên');
    expect(rejected, 0);
  });

  test('403 trang HTML của WAF ⇒ GIỮ phiên', () async {
    final (prefs, rejected) = await run((403, '<html>Access denied</html>', 'text/html'));
    expect(prefs.getString(AppConstants.keyRefreshToken), 'refresh-old');
    expect(rejected, 0);
  });

  test('máy chủ từ chối bằng JSON (refresh token hết hạn) ⇒ vẫn xoá phiên, về đăng nhập', () async {
    final (prefs, rejected) = await run(
        (400, jsonEncode({'success': false, 'code': 'INVALID_REFRESH_TOKEN', 'message': 'Hết hạn'}), Headers.jsonContentType));
    expect(prefs.getString(AppConstants.keyRefreshToken), isNull);
    expect(rejected, 1);
  });
}
