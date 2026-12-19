import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
// ignore: depend_on_referenced_packages
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
import 'package:vthm_dms/core/localization/language_provider.dart';
import 'package:vthm_dms/core/location/location_provider.dart';
import 'package:vthm_dms/core/router/app_router.dart';
import 'package:vthm_dms/core/widgets/location_dialog.dart';

/// #27336 — kiểm CHỦ ĐỘNG «Vị trí chính xác»: máy chỉ cấp vị trí gần đúng ⇒ hộp thoại dẫn tới Cài đặt; bật lại ⇒ tự đóng.
class _FakeGeolocator extends GeolocatorPlatform {
  bool serviceEnabled = true;
  LocationPermission permission = LocationPermission.whileInUse;
  LocationAccuracyStatus accuracyStatus = LocationAccuracyStatus.reduced;
  bool accuracyThrows = false;

  @override
  Future<LocationAccuracyStatus> getLocationAccuracy() async {
    if (accuracyThrows) throw Exception('kênh nền tảng lỗi');
    return accuracyStatus;
  }

  @override
  Future<bool> isLocationServiceEnabled() async => serviceEnabled;

  @override
  Future<LocationPermission> checkPermission() async => permission;

  @override
  Stream<ServiceStatus> getServiceStatusStream() => const Stream.empty();
}

void main() {
  late _FakeGeolocator fake;

  setUp(() {
    fake = _FakeGeolocator();
    GeolocatorPlatform.instance = fake;
    LocationPermissionDialog.isShowing = false;
    LocationPermissionDialog.currentDialogType = null;
  });

  Future<(LocationNotifier, ProviderContainer)> dung(WidgetTester tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(navigatorKey: rootNavigatorKey, home: const Scaffold(body: SizedBox())),
    ));
    final n = container.read(locationProvider.notifier)..clock = () => DateTime(2026, 12, 19, 10);
    await tester.pumpAndSettle();
    return (n, container);
  }

  final hopThoai = find.byIcon(Icons.gps_not_fixed_rounded);

  Future<void> dong(WidgetTester tester) async {
    LocationPermissionDialog.dismiss();
    await tester.pumpAndSettle();
  }

  testWidgets('vào màn chính nhắc MỘT lần; quay lại (máy ảnh…) vẫn gần đúng không nhắc lại; bật lại ⇒ tự đóng; tắt lại ⇒ nhắc lại', (tester) async {
    final (n, _) = await dung(tester);
    expect(hopThoai, findsNothing, reason: 'khởi động (LocationNotifier) không tự nhắc — chỉ màn chính gọi');

    await n.checkPreciseAccuracy();
    await tester.pumpAndSettle();
    expect(hopThoai, findsOneWidget);
    await dong(tester);

    await n.checkPreciseAccuracy(); // resume từ máy ảnh
    await tester.pumpAndSettle();
    expect(hopThoai, findsNothing, reason: 'đã nhắc hôm nay');

    fake.accuracyStatus = LocationAccuracyStatus.precise; // bật lại
    await n.checkPreciseAccuracy();
    await tester.pumpAndSettle();

    fake.accuracyStatus = LocationAccuracyStatus.reduced; // vừa tắt lại
    await n.checkPreciseAccuracy();
    await tester.pumpAndSettle();
    expect(hopThoai, findsOneWidget, reason: 'vừa đổi chính xác → gần đúng ⇒ nhắc lại');
    fake.accuracyStatus = LocationAccuracyStatus.precise;
    await n.checkPreciseAccuracy();
    await tester.pumpAndSettle();
    expect(hopThoai, findsNothing, reason: 'hộp thoại của mình ⇒ tự đóng khi bật lại');
  });

  testWidgets('vừa tắt vị trí chính xác đúng lúc hộp thoại khác đang hiện ⇒ lượt sau VẪN nhắc', (tester) async {
    final (n, _) = await dung(tester);
    await n.checkPreciseAccuracy();
    await tester.pumpAndSettle();
    await dong(tester);
    fake.accuracyStatus = LocationAccuracyStatus.precise;
    await n.checkPreciseAccuracy();
    fake.accuracyStatus = LocationAccuracyStatus.reduced; // vừa tắt
    n.showLocationDisabledDialog(); // hộp thoại khác đang hiện
    await tester.pumpAndSettle();
    await n.checkPreciseAccuracy();
    await dong(tester);
    await n.checkPreciseAccuracy();
    await tester.pumpAndSettle();
    expect(hopThoai, findsOneWidget);
    await dong(tester);
  });

  testWidgets('sang NGÀY mới vẫn gần đúng ⇒ nhắc lại; lỗi đọc trạng thái ⇒ không đóng hộp thoại, không tính là đã bật lại', (tester) async {
    final (n, _) = await dung(tester);
    await n.checkPreciseAccuracy();
    await tester.pumpAndSettle();
    expect(hopThoai, findsOneWidget);

    fake.accuracyThrows = true; // lỗi kênh nền tảng lúc hộp thoại của mình đang mở
    await n.checkPreciseAccuracy();
    await tester.pumpAndSettle();
    expect(hopThoai, findsOneWidget, reason: 'lỗi đọc KHÔNG coi là đã bật lại');
    await dong(tester);

    fake.accuracyThrows = false;
    await n.checkPreciseAccuracy();
    await tester.pumpAndSettle();
    expect(hopThoai, findsNothing, reason: 'lỗi không tạo cạnh «vừa tắt» giả');

    n.clock = () => DateTime(2026, 12, 20, 8);
    await n.checkPreciseAccuracy();
    await tester.pumpAndSettle();
    expect(hopThoai, findsOneWidget, reason: 'ngày mới ⇒ nhắc lại');
    await dong(tester);
  });

  testWidgets('chưa cấp quyền / GPS tắt ⇒ KHÔNG nhắc vị trí chính xác (đọc mới, không tin state mặc định)', (tester) async {
    fake.permission = LocationPermission.deniedForever;
    final (n, _) = await dung(tester);
    await n.checkPreciseAccuracy();
    await tester.pumpAndSettle();
    expect(hopThoai, findsNothing);

    fake
      ..permission = LocationPermission.whileInUse
      ..serviceEnabled = false;
    await n.checkPreciseAccuracy();
    await tester.pumpAndSettle();
    expect(hopThoai, findsNothing);
  });

  testWidgets('hộp thoại do check-in mở (không phải của mình) KHÔNG bị tự đóng', (tester) async {
    final (n, _) = await dung(tester);
    LocationPermissionDialog.show(
      rootNavigatorKey.currentContext!,
      type: LocationDialogType.reducedAccuracy,
      strings: ProviderScope.containerOf(rootNavigatorKey.currentContext!).read(stringsProvider),
      onPrimaryAction: () {},
    );
    await tester.pumpAndSettle();
    fake.accuracyStatus = LocationAccuracyStatus.precise;
    await n.checkPreciseAccuracy();
    await tester.pumpAndSettle();
    expect(hopThoai, findsOneWidget);
    await dong(tester);
  });

  testWidgets('đã cấp quyền mà hộp thoại «chưa cấp quyền» cũ còn treo ⇒ tự đóng', (tester) async {
    fake.permission = LocationPermission.deniedForever;
    final (n, _) = await dung(tester);
    n.showPermissionDeniedForeverDialog();
    await tester.pumpAndSettle();
    expect(LocationPermissionDialog.currentDialogType, LocationDialogType.permissionDeniedForever);
    fake.permission = LocationPermission.whileInUse;
    await n.checkLocationStatus(showDialogIfDisabled: true);
    await tester.pumpAndSettle();
    expect(LocationPermissionDialog.isShowing, isFalse);
  });
}
