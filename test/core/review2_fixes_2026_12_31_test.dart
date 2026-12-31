import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/router/app_router.dart';
import 'package:vthm_dms/core/services/erp_link_request_service.dart';
import 'package:vthm_dms/core/utils/pop_own_route.dart';
import 'package:vthm_dms/core/widgets/offline_dialog.dart';
import 'package:vthm_dms/features/attendance/domain/entities/attendance_entity.dart';
import 'package:vthm_dms/features/attendance/domain/repositories/attendance_repository.dart';
import 'package:vthm_dms/features/attendance/domain/usecases/attendance_usecases.dart';
import 'package:vthm_dms/features/attendance/presentation/viewmodels/attendance_view_model.dart';
import 'package:vthm_dms/features/customer/data/repositories/customer_repository_impl.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_entity.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_meta_entity.dart';
import 'package:vthm_dms/features/customer/presentation/screens/add_customer_screen.dart';
import 'package:vthm_dms/features/customer/presentation/screens/edit_customer_screen.dart';
import 'package:vthm_dms/features/customer/presentation/widgets/pending_sync_dismissible.dart';
import 'package:vthm_dms/features/route/domain/entities/route_entity.dart';
import 'package:vthm_dms/features/route/presentation/providers/user_routes_provider.dart';

import '../edit_customer_screen_test.dart' show MockCustomerRepository;
import '../helpers/fake_erp_link_request_service.dart';

/// Rà soát lượt hai 31/12/2026 trước bản 1.0.20.
void main() {
  group('đóng hộp chụp ảnh chấm công (popOwnRoute)', () {
    late BuildContext root;
    late BuildContext own;

    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (c) {
          root = c;
          return const Text('CHẤM CÔNG');
        }),
      ));
      showDialog<void>(
        context: root,
        builder: (c) {
          own = c;
          return const Dialog(child: Text('ĐANG GỬI'));
        },
      );
      await tester.pumpAndSettle();
    }

    testWidgets('hộp «Mất mạng» nằm trên ⇒ hộp chụp ảnh vẫn đóng', (tester) async {
      await open(tester);
      OfflineDisconnectDialog.show(root);
      await tester.pumpAndSettle();
      popOwnRoute(own);
      await tester.pumpAndSettle();
      expect(find.text('ĐANG GỬI'), findsNothing);
      expect(find.text('CHẤM CÔNG'), findsOneWidget);
    });

    testWidgets('người dùng đã tự đóng trong lúc chờ ⇒ không gỡ nhầm màn dưới', (tester) async {
      await open(tester);
      Navigator.of(own).pop();
      await tester.pump(const Duration(milliseconds: 20)); // đang chạy hiệu ứng đóng
      popOwnRoute(own);
      await tester.pumpAndSettle();
      expect(find.text('CHẤM CÔNG'), findsOneWidget);
    });
  });

  testWidgets('chạm thông báo tới tab: đang ở màn check-in thì ở lại, đang ở tab khác thì chuyển tab', (tester) async {
    final router = GoRouter(
      navigatorKey: rootNavigatorKey,
      initialLocation: '/home',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (_, __, shell) => Scaffold(body: shell),
          branches: [
            for (final p in ['/home', '/routes'])
              StatefulShellBranch(routes: [GoRoute(path: p, builder: (_, __) => Text('TAB $p'))]),
          ],
        ),
        GoRoute(path: '/check-in', parentNavigatorKey: rootNavigatorKey, builder: (_, __) => const Scaffold(body: Text('CHECK-IN'))),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    openFromNotification(rootNavigatorKey.currentContext!, '/check-in');
    await tester.pumpAndSettle();
    expect(find.text('CHECK-IN'), findsOneWidget);
    openFromNotification(rootNavigatorKey.currentContext!, '/routes');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('CHECK-IN'), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();
    openFromNotification(rootNavigatorKey.currentContext!, '/routes');
    await tester.pumpAndSettle();
    expect(find.text('TAB /routes'), findsOneWidget);
  });

  test('chấm công xong mà lượt tải bắt đầu TRƯỚC khi chấm mới về ⇒ không đè giờ Vào vừa chấm', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = _SlowDetailRepo();
    final vm = AttendanceViewModel(
      getConfigUseCase: GetAttendanceConfigUseCase(repo),
      punchUseCase: PunchAttendanceUseCase(repo),
      uploadPhotoUseCase: UploadPunchPhotoUseCase(repo),
      getHistoryUseCase: GetAttendanceHistoryUseCase(repo),
      getAttendanceDetailUseCase: GetAttendanceDetailUseCase(repo),
      attendanceRepository: repo,
    );
    addTearDown(vm.dispose);
    await pumpEventQueue();
    expect(vm.state.config!.canPunch, isTrue);

    // Quay về từ máy ảnh ⇒ app tải lại; cấu hình + lịch sử đã lấy xong, còn chờ chi tiết.
    repo.gate = Completer<void>();
    final stale = vm.loadInitialData();
    await pumpEventQueue();
    await vm.punch(position: _pos());
    await pumpEventQueue();
    expect(vm.state.config!.canPunch, isFalse);
    expect(vm.state.history, hasLength(1));

    repo.gate!.complete();
    await stale;
    expect(vm.state.config!.canPunch, isFalse, reason: 'lỗi cũ: nút quay lại «Chấm Vào»');
    expect(vm.state.history, hasLength(1));
    expect(vm.state.latestPunch, isNotNull);
    expect(vm.state.status.name, 'loaded');
  });

  testWidgets('vuốt xoá điểm bán mà bị từ chối ⇒ thẻ còn nguyên + có câu báo; xoá được thì báo đã xoá', (tester) async {
    var allowed = false;
    final items = ['A'];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (_, set) => ListView(children: [
            for (final t in items)
              PendingSyncDismissible(
                key: ValueKey(t),
                itemKey: t,
                title: t,
                isPending: true,
                onConfirmDelete: () async {
                  if (allowed) set(() => items.remove(t));
                  return allowed;
                },
                child: SizedBox(height: 80, width: 600, child: Text('THẺ $t')),
              ),
          ]),
        ),
      ),
    ));
    Future<void> swipeAndConfirm() async {
      await tester.drag(find.text('THẺ A'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.textContaining(RegExp('X[oó][aá]'))).last);
      await tester.pumpAndSettle();
    }

    await swipeAndConfirm();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.text('THẺ A')).height, greaterThan(0));
    expect(find.textContaining('không xoá được trên máy'), findsOneWidget);

    allowed = true;
    await swipeAndConfirm();
    expect(tester.takeException(), isNull);
    expect(find.text('THẺ A'), findsNothing);
    expect(find.textContaining('Đã xóa bản ghi'), findsOneWidget);
  });

  testWidgets('sửa điểm bán khi quản trị ẩn ô Toạ độ + Ảnh ⇒ không gửi lệnh xoá hai thứ đó', (tester) async {
    const c = CustomerEntity(
      id: 303, code: 'KH1', name: 'Điểm A', type: 'Đại lý', route: '', address: 'Hà Nội', phone: '0912345678', contactPerson: 'A',
      regionId: 1, lat: 21.0, lng: 105.8, photoUrls: ['0123456789abcdef0123456789abcdef'],
    );
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = _CapturingRepo(c);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        customerRepositoryProvider.overrideWithValue(repo),
        erpLinkRequestServiceProvider.overrideWithValue(FakeErpLinkRequestService()),
        customerFormSchemaProvider.overrideWith((ref) => Stream.value({
              'status': 'success',
              'data': {
                'form': {'name': 'Hồ sơ điểm bán'},
                'version': '1.0',
                'fields': [
                  {'code': 'name', 'label': 'Tên điểm bán', 'type': 'text', 'is_required': true, 'section': 'Chung'},
                ],
              },
            })),
        customerMetaProvider.overrideWith((ref) async => const CustomerMetaData()),
        userAssignedRoutesProvider.overrideWith((ref) async => const <UserRouteEntity>[]),
      ],
      child: const MaterialApp(home: EditCustomerScreen(customer: c)),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Điểm A').first, 'Điểm B');
    await tester.pump();
    await tester.tap(find.text('CẬP NHẬT THÔNG TIN ĐIỂM BÁN'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(repo.changes?['name'], 'Điểm B');
    expect(repo.changes!.containsKey('coords'), isFalse, reason: 'coords: null = xoá toạ độ');
    expect(repo.changes!.containsKey('photo_tokens'), isFalse, reason: 'photo_tokens rỗng = xoá hết ảnh');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}

class _CapturingRepo extends MockCustomerRepository {
  _CapturingRepo(super.mockCustomer);

  Map<String, dynamic>? changes;

  @override
  Future<CustomerEntity> updateCustomer({required int id, required Map<String, dynamic> changes, String? clientUuid}) async {
    this.changes = changes;
    return mockCustomer;
  }
}

class _Detail implements AttendanceDetailEntity {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Máy chủ giả: chấm rồi thì `canPunch` = false; [gate] giữ bước tải chi tiết.
class _SlowDetailRepo implements AttendanceRepository {
  final punches = <AttendancePunchEntity>[];
  Completer<void>? gate;

  @override
  Future<AttendanceConfigEntity> getConfig({double? lat, double? lng, bool cacheOnly = false}) async => AttendanceConfigEntity(
        canPunch: punches.isEmpty,
        group: const AttendanceGroupEntity(code: 'G', name: 'G', enforceGeofence: true),
        photo: const AttendancePhotoConfigEntity(minPhotos: 0, maxPhotos: 2),
        locations: const [],
      );

  @override
  Future<List<AttendancePunchEntity>> getHistory({int days = 30}) async => List.of(punches);

  @override
  Future<AttendanceDetailEntity> getAttendanceDetail() async {
    await gate?.future;
    return _Detail();
  }

  @override
  Future<AttendancePunchEntity> punch({
    required double lat,
    required double lng,
    double? accuracyM,
    bool? isMockLocation,
    String? clientUuid,
    int? geofenceId,
  }) async {
    final p = AttendancePunchEntity(
      id: 1,
      punchAt: DateTime.now().toIso8601String(),
      clientUuid: clientUuid ?? '',
      lat: lat,
      lng: lng,
      requirements: const AttendanceRequirementsEntity(),
    );
    punches.add(p);
    return p;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

Position _pos() => Position(
    latitude: 21, longitude: 105.8, timestamp: DateTime.now(), accuracy: 5, altitude: 0, altitudeAccuracy: 0, heading: 0,
    headingAccuracy: 0, speed: 0, speedAccuracy: 0);
