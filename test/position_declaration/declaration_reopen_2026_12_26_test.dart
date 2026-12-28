import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:vthm_dms/core/rules/mobile_rules_model.dart';
import 'package:vthm_dms/core/services/location_service.dart';
import 'package:vthm_dms/features/position_declaration/domain/entities/position_declaration_entity.dart';
import 'package:vthm_dms/features/position_declaration/domain/entities/position_reason_entity.dart';
import 'package:vthm_dms/features/position_declaration/domain/repositories/position_declaration_repository.dart';
import 'package:vthm_dms/features/position_declaration/presentation/viewmodels/position_declaration_view_model.dart';

/// Mở lại module Khai báo vị trí (26/12/2026): vị trí và danh mục lý do phải là của LẦN MỞ NÀY.
const _cu = PositionReasonEntity(id: 1, code: '001', name: 'Lý do đã xoá');
const _moi = PositionReasonEntity(id: 2, code: '002', name: 'Lý do còn dùng');

class _Repo implements PositionDeclarationRepository {
  List<PositionReasonEntity> cache = const [_cu, _moi];
  List<PositionReasonEntity> server = const [_moi];

  @override
  Future<List<PositionReasonEntity>> getActiveReasons({bool forceRefresh = false}) async => forceRefresh ? server : cache;

  @override
  Future<List<PositionDeclarationEntity>> getLocalDeclarations() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Position _pos(double lat, {Duration age = Duration.zero}) => Position(
      latitude: lat,
      longitude: 105,
      timestamp: DateTime.now().subtract(age),
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

class _Location implements LocationService {
  Position? fresh;
  Position? cached;

  @override
  Future<Position?> getFreshPosition({Duration timeLimit = const Duration(seconds: 8)}) async => fresh;

  @override
  Future<Position?> checkAndGetLocation(BuildContext context, {bool showDialog = true}) async => cached;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Location location;
  late _Repo repo;
  late PositionDeclarationViewModel vm;

  Future<BuildContext> open(WidgetTester tester, {int minPhotos = 1}) async {
    repo = _Repo();
    location = _Location();
    vm = PositionDeclarationViewModel(repository: repo, locationService: location, rules: () => PositionRules(minPhotos: minPhotos));
    addTearDown(vm.dispose);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    return tester.element(find.byType(SizedBox));
  }

  testWidgets('có GPS mới thì dùng GPS mới, không dùng vị trí trong bộ nhớ đệm', (tester) async {
    final context = await open(tester);
    location
      ..fresh = _pos(21)
      ..cached = _pos(10);
    await vm.fetchCurrentLocation(context);
    expect(vm.state.lat, 21);
  });

  testWidgets('mở lại màn mà không lấy được GPS ⇒ không giữ toạ độ lần trước, không gửi được', (tester) async {
    final context = await open(tester);
    location.fresh = _pos(10);
    await vm.fetchCurrentLocation(context);
    vm.setResolvedAddress(10, 105, 'Chỗ cũ');
    expect(vm.state.address, 'Chỗ cũ');

    location.fresh = null;
    await vm.fetchCurrentLocation(context);
    expect(vm.state.lat, isNull);
    expect(vm.state.address, isNull);
    expect(vm.state.canSubmit, isFalse);

    vm.setResolvedAddress(10, 105, 'Chỗ cũ'); // lượt tra của lần mở trước về muộn
    expect(vm.state.lat, isNull);
    expect(vm.state.address, isNull);
  });

  testWidgets('GPS mới hỏng: vị trí đệm vừa lấy thì nhận, từ hàng giờ trước thì chặn', (tester) async {
    final context = await open(tester);
    location.cached = _pos(10, age: const Duration(minutes: 1));
    await vm.fetchCurrentLocation(context);
    expect(vm.state.lat, 10);

    location.cached = _pos(10, age: const Duration(hours: 3));
    await vm.fetchCurrentLocation(context);
    expect(vm.state.lat, isNull);
    expect(vm.state.errorMessage, contains('Chưa lấy được vị trí GPS mới'));
  });

  testWidgets('xoá vị trí là xoá thật; chưa có vị trí thì không cho chụp ảnh', (tester) async {
    final context = await open(tester);
    location.fresh = _pos(10);
    await vm.fetchCurrentLocation(context);
    vm.clearLocation();
    expect(vm.state.lat, isNull);
    expect(vm.state.canSubmit, isFalse);
    expect(await vm.takePhotoFromCamera(), isFalse);
    expect(vm.state.errorMessage, contains('Chưa có vị trí GPS'));
  });

  testWidgets('lý do đang chọn bị xoá trên One ⇒ bỏ chọn và báo, không tự đổi sang lý do khác', (tester) async {
    await open(tester);
    expect(vm.state.selectedReason?.id, 1);
    await vm.loadReasons(forceRefresh: true);
    expect(vm.state.reasons.map((r) => r.id), [2]);
    expect(vm.state.selectedReason, isNull);
    expect(vm.state.errorMessage, contains('Lý do đã xoá'));

    await vm.loadReasons(forceRefresh: true); // mở lại màn: vẫn chờ người dùng chọn
    expect(vm.state.selectedReason, isNull);
  });

  testWidgets('One tắt hết lý do ⇒ không còn lý do nào được chọn', (tester) async {
    await open(tester);
    repo.server = const [];
    await vm.loadReasons(forceRefresh: true);
    expect(vm.state.reasons, isEmpty);
    expect(vm.state.selectedReason, isNull);
  });

  testWidgets('số ảnh tối thiểu theo máy chủ', (tester) async {
    final context = await open(tester, minPhotos: 2);
    location.fresh = _pos(10);
    await vm.fetchCurrentLocation(context);
    final (ok, message) = await vm.submitDeclaration();
    expect(ok, isFalse);
    expect(message, contains('ít nhất 2 ảnh'));
  });
}
