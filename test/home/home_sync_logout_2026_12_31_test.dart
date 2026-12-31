import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/database/database_provider.dart';
import 'package:vthm_dms/core/widgets/app_refresh_indicator.dart';
import 'package:vthm_dms/core/widgets/sync_progress.dart';
import 'package:vthm_dms/features/consent/data/privacy_consent_service.dart';
import 'package:vthm_dms/features/forms/data/services/route_customers_service.dart';
import 'package:vthm_dms/features/home/domain/entities/dashboard_entity.dart';
import 'package:vthm_dms/features/home/domain/usecases/get_dashboard_usecase.dart';
import 'package:vthm_dms/features/home/presentation/screens/home_screen.dart';
import 'package:vthm_dms/features/home/presentation/viewmodels/home_view_model.dart';

/// Bước tải điểm bán theo tuyến đứng chờ tới khi test cho xong.
class _SlowRouteCustomers implements RouteCustomersService {
  final started = Completer<void>();
  final gate = Completer<void>();

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #getRouteCustomers) return super.noSuchMethod(invocation);
    started.complete();
    return gate.future.then<Never>((_) => throw Exception('mất mạng'));
  }
}

class _Dashboard implements GetDashboardUseCase {
  @override
  Future<DashboardEntity> call() async => const DashboardEntity(
        greeting: DashboardGreetingEntity(userName: 'Nhân viên thử', role: '', currentDate: ''),
        attendance: DashboardAttendanceEntity(isCheckedIn: true, checkInTime: '', statusLabel: ''),
        routeSummary: DashboardRouteEntity(routeName: '', completedCount: 0, totalCount: 0, progressPercent: 0, nextStop: ''),
        formSummary: DashboardFormSummaryEntity(pendingCount: 0, completedCount: 0, overdueCount: 0),
        recentActivities: [],
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ConsentPending extends PrivacyConsentGate {
  _ConsentPending(super.service);

  @override
  Future<void> check() async {}
}

/// Đăng xuất lúc Trang chủ đang đồng bộ (lỗi 6282 trên prod, 29/12/2026): lượt đồng bộ dừng êm, thanh tiến trình tự đóng —
/// trước đây hàm chết vì dùng `ref` sau dispose nên thanh nằm lại ở màn đăng nhập tới 10 phút.
void main() {
  testWidgets('đăng xuất giữa lượt đồng bộ ⇒ không ném lỗi, thanh tiến trình đóng', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final slow = _SlowRouteCustomers();
    final container = ProviderContainer(overrides: [
      routeCustomersServiceProvider.overrideWithValue(slow),
      getDashboardUseCaseProvider.overrideWithValue(_Dashboard()),
      pendingSyncCountProvider.overrideWith((ref) => Stream.value(0)),
      privacyConsentGateProvider.overrideWith((ref) => _ConsentPending(ref.read(privacyConsentServiceProvider))),
    ]);
    addTearDown(container.dispose);
    final loggedOut = ValueNotifier(false);
    addTearDown(loggedOut.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: ValueListenableBuilder(
          valueListenable: loggedOut,
          builder: (_, out, __) => out ? const Scaffold(body: Text('đăng nhập')) : const HomeScreen(),
        ),
      ),
    ));
    await tester.pump();

    final sync = tester.widget<AppRefreshIndicator>(find.byType(AppRefreshIndicator)).onRefresh();
    Object? error;
    var done = false;
    unawaited(sync.then<void>((_) {}, onError: (Object e) => error = e).whenComplete(() => done = true));
    for (var i = 0; i < 50 && !slow.started.isCompleted; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(slow.started.isCompleted, isTrue);
    expect(find.byType(SyncProgressBar), findsOneWidget);

    loggedOut.value = true;
    await tester.pump();
    expect(find.text('đăng nhập'), findsOneWidget);
    slow.gate.complete();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(error, isNull);
    expect(done, isTrue);
    expect(find.byType(SyncProgressBar), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
