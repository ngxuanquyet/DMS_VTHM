import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/constants/app_constants.dart';
import 'package:vthm_dms/features/employee_tracking/data/datasources/employee_tracking_api_service.dart';
import 'package:vthm_dms/features/employee_tracking/data/datasources/employee_tracking_local_storage.dart';
import 'package:vthm_dms/features/employee_tracking/presentation/services/employee_tracking_service.dart';

/// Lỗi prod 02/12/2026: iPhone mở app khi chưa có quyền vị trí ("Hỏi lần sau" / "Cho phép một lần") ⇒
/// check-in vẫn có toạ độ (luồng check-in tự xin quyền) nhưng KHÔNG có điểm GPS định kỳ nào, vì quyền chỉ
/// được đọc một lần lúc startService. Quay lại foreground (kể cả sau hộp thoại xin quyền) phải đọc lại quyền.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({AppConstants.keyUserData: jsonEncode({'id': 42})});
  });

  EmployeeTrackingApiService pendingApi() {
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        handler.resolve(Response(
          requestOptions: options,
          statusCode: 200,
          data: <String, dynamic>{
            'success': true,
            'data': {'enabled': true, 'next_interval_sec': 180, 'pending_request': null},
          },
        ));
      },
    ));
    return EmployeeTrackingApiService(dio);
  }

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

  test('Cấp quyền SAU startService ⇒ quay lại foreground thì bắt đầu chia sẻ vị trí', () async {
    var perm = LocationPermission.denied;
    final n = EmployeeTrackingNotifier(
      apiService: pendingApi(),
      storage: EmployeeTrackingLocalStorage(),
      checkPermission: () async => perm,
    );
    addTearDown(n.dispose);

    await n.startService();
    expect(n.state.isSharing, isFalse);

    perm = LocationPermission.whileInUse; // người dùng vừa cho phép ở hộp thoại check-in
    n.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await settle();
    expect(n.state.isPermissionGranted, isTrue);
    expect(n.state.isSharing, isTrue);
  });

  test('Bị thu quyền giữa chừng ⇒ quay lại foreground thì ngừng chia sẻ', () async {
    var perm = LocationPermission.always;
    final n = EmployeeTrackingNotifier(
      apiService: pendingApi(),
      storage: EmployeeTrackingLocalStorage(),
      checkPermission: () async => perm,
    );
    addTearDown(n.dispose);

    await n.startService();
    expect(n.state.isSharing, isTrue);

    perm = LocationPermission.deniedForever;
    n.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await settle();
    expect(n.state.isSharing, isFalse);
  });

  test('Chưa startService (chưa đồng ý điều khoản) ⇒ quay lại foreground KHÔNG tự bật chia sẻ', () async {
    final n = EmployeeTrackingNotifier(
      apiService: pendingApi(),
      storage: EmployeeTrackingLocalStorage(),
      checkPermission: () async => LocationPermission.always,
    );
    addTearDown(n.dispose);

    n.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await settle();
    expect(n.state.isPermissionGranted, isFalse);
    expect(n.state.isSharing, isFalse);
  });
}
