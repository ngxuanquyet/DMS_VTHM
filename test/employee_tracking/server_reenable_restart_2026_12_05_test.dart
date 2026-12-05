// ignore_for_file: invalid_use_of_protected_member
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/constants/app_constants.dart';
import 'package:vthm_dms/features/employee_tracking/data/datasources/employee_tracking_api_service.dart';
import 'package:vthm_dms/features/employee_tracking/data/datasources/employee_tracking_local_storage.dart';
import 'package:vthm_dms/features/employee_tracking/presentation/services/employee_tracking_service.dart';

/// #26462 — GPS nền bị máy chủ chặn (tắt tính năng / 403) rồi máy chủ mở lại: refreshPendingRequest gỡ cờ nhưng chỉ khởi
/// động lại khi đổi NHỊP ⇒ không gửi GPS tới lần quay lại foreground kế tiếp; cờ 403 không bao giờ được gỡ trong phiên.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({AppConstants.keyUserData: jsonEncode({'id': 42})}));

  var enabled = false;
  EmployeeTrackingApiService api() {
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) => handler.resolve(Response(
        requestOptions: options,
        statusCode: 200,
        data: <String, dynamic>{
          'success': true,
          'data': {'enabled': enabled, 'next_interval_sec': 180, 'pending_request': null},
        },
      )),
    ));
    return EmployeeTrackingApiService(dio);
  }

  test('máy chủ bật lại tính năng (cùng nhịp) ⇒ bắt đầu gửi ngay, không chờ quay lại foreground', () async {
    enabled = false;
    final n = EmployeeTrackingNotifier(
        apiService: api(), storage: EmployeeTrackingLocalStorage(), checkPermission: () async => LocationPermission.always);
    addTearDown(n.dispose);
    await n.startService();
    expect(n.isTrackingActive, isFalse);

    enabled = true;
    await n.refreshPendingRequest();
    expect(n.state.isSharing, isTrue);
    expect(n.isTrackingActive, isTrue, reason: 'lỗi cũ: chỉ khởi động lại khi đổi nhịp gửi');
  });

  test('đã bị 403 ⇒ /pending trả lời bình thường thì gỡ cờ, gửi lại', () async {
    enabled = true;
    final n = EmployeeTrackingNotifier(
        apiService: api(), storage: EmployeeTrackingLocalStorage(), checkPermission: () async => LocationPermission.always);
    addTearDown(n.dispose);
    await n.startService();
    n.state = n.state.copyWith(isPermissionForbidden: true);
    expect(n.state.isSharing, isFalse);

    await n.refreshPendingRequest();
    expect(n.state.isPermissionForbidden, isFalse, reason: 'lỗi cũ: cờ 403 giữ suốt phiên');
    expect(n.isTrackingActive, isTrue);
  });
}
