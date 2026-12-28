import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:vthm_dms/core/rules/mobile_rules_model.dart';
import 'package:vthm_dms/core/services/location_service.dart';
import 'package:vthm_dms/features/position_declaration/data/models/position_declaration_request_model.dart';
import 'package:vthm_dms/features/position_declaration/domain/entities/position_declaration_entity.dart';
import 'package:vthm_dms/features/position_declaration/domain/entities/position_reason_entity.dart';
import 'package:vthm_dms/features/position_declaration/domain/repositories/position_declaration_repository.dart';
import 'package:vthm_dms/features/position_declaration/presentation/viewmodels/position_declaration_view_model.dart';
import 'package:vthm_dms/features/travel/data/models/travel_leg_model.dart';

/// Điều kiện khai báo theo lý do (chủ hệ thống chốt 28/12/2026): chọn điểm bán liên quan · chỉ tại văn phòng.
const _khieuNai = PositionReasonEntity(id: 1, code: '001', name: 'Xử lý khiếu nại', requiresOutlet: true);
const _vanPhong = PositionReasonEntity(id: 2, code: '002', name: 'Tại văn phòng', officeOnly: true);
const _khac = PositionReasonEntity(id: 3, code: '003', name: 'Khác');

class _Repo implements PositionDeclarationRepository {
  PositionDeclarationEntity? sent;

  @override
  Future<List<PositionReasonEntity>> getActiveReasons({bool forceRefresh = false}) async => const [_khac, _khieuNai, _vanPhong];

  @override
  Future<List<PositionDeclarationEntity>> getLocalDeclarations() async => const [];

  @override
  Future<PositionDeclarationEntity> submitDeclaration(PositionDeclarationEntity declaration) async => sent = declaration;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Location implements LocationService {
  double lat = 21;
  Duration age = Duration.zero;
  double accuracy = 5;

  @override
  Future<Position?> getFreshPosition({Duration timeLimit = const Duration(seconds: 8)}) async => Position(
      latitude: lat, longitude: 105, timestamp: DateTime.now().subtract(age), accuracy: accuracy, altitude: 0, altitudeAccuracy: 0, heading: 0,
      headingAccuracy: 0, speed: 0, speedAccuracy: 0);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Picker implements ImagePicker {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<XFile?>.value(XFile('khong_co_${_n++}.jpg'));

  int _n = 0;
}

void main() {
  late _Repo repo;
  late _Location location;
  late PositionDeclarationViewModel vm;
  var rules = const PositionRules(minPhotos: 0);

  Future<void> open(WidgetTester tester) async {
    repo = _Repo();
    location = _Location();
    vm = PositionDeclarationViewModel(repository: repo, locationService: location, rules: () => rules, picker: _Picker());
    addTearDown(vm.dispose);
    await tester.pumpWidget(const SizedBox());
    await vm.fetchCurrentLocation(tester.element(find.byType(SizedBox)));
  }

  testWidgets('lý do đòi điểm bán: chưa chọn thì không gửi; chọn rồi thì gửi kèm; đổi lý do thì bỏ điểm bán', (tester) async {
    await open(tester);
    vm.selectReason(_khieuNai);
    expect((await vm.submitDeclaration()).$1, isFalse);
    expect(repo.sent, isNull);

    vm.setOutlet(77);
    vm.selectReason(_khac);
    expect(vm.state.outletId, isNull);

    vm.selectReason(_khieuNai);
    vm.setOutlet(77);
    expect((await vm.submitDeclaration()).$1, isTrue);
    expect(repo.sent!.outletId, 77);
    expect(vm.state.outletId, isNull, reason: 'gửi xong thì ô chọn trống lại');
    expect(PositionDeclarationEntity.fromJson(repo.sent!.toJson()).outletId, 77);
    expect(const PositionDeclarationRequestModel(reasonId: 1, outletId: 77, lat: 1, lng: 1).toJson()['outlet_id'], 77);
  });

  testWidgets('lý do chỉ tại văn phòng: ngoài bán kính thì chặn kèm khoảng cách, trong bán kính thì gửi được', (tester) async {
    rules = PositionRules.fromJson(const {
      'min_photos': 0,
      'offices': [
        {'id': 1, 'name': 'VP Hà Nội', 'lat': 21.0, 'lng': 105.0, 'radius_m': 200},
        {'id': 2, 'name': 'CN Cần Thơ', 'lat': 10.0, 'lng': 105.0, 'radius_m': 200},
      ],
    });
    addTearDown(() => rules = const PositionRules(minPhotos: 0));
    await open(tester);
    vm.selectReason(_vanPhong);
    expect(vm.reasonProblem(), isNull);

    location.lat = 21.02; // ~2,2 km
    await vm.fetchCurrentLocation(null);
    expect(vm.reasonProblem(), allOf(contains('VP Hà Nội'), contains('2,0 km')));
    expect((await vm.submitDeclaration()).$1, isFalse);
    expect(repo.sent, isNull);
    vm.selectReason(_khac);
    expect(vm.reasonProblem(), isNull);
  });

  testWidgets('màn mở lâu rồi mới gửi: đo lại vị trí; đã đi xa thì bỏ ảnh cũ và chưa gửi', (tester) async {
    await open(tester);
    location.lat = 21.5;
    expect(await vm.ensureFreshLocation(null), isTrue);
    expect(vm.state.lat, 21, reason: 'vừa lấy xong thì không đo lại');

    location
      ..age = const Duration(minutes: 10)
      ..lat = 21;
    await vm.fetchCurrentLocation(null);
    location
      ..age = Duration.zero
      ..lat = 21.0005; // ~55 m
    expect(await vm.ensureFreshLocation(null), isTrue);
    expect(vm.state.lat, 21.0005);

    expect(await tester.runAsync(vm.takePhotoFromCamera), isTrue);
    location.lat = 21.2; // ~22 km
    await vm.fetchCurrentLocation(null); // người dùng tự bấm «Cập nhật lại vị trí» rồi gửi
    expect(await vm.ensureFreshLocation(null), isFalse);
    expect(vm.state.photos, isEmpty);
    expect(vm.state.errorMessage, contains('vị trí đã thay đổi'));
    expect(vm.state.lat, 21.2);

    // Ảnh chỗ cũ + ảnh chỗ mới: chỉ bỏ tấm chụp ở chỗ cũ.
    expect(await tester.runAsync(vm.takePhotoFromCamera), isTrue);
    location.lat = 21.4;
    await vm.fetchCurrentLocation(null);
    expect(await tester.runAsync(vm.takePhotoFromCamera), isTrue);
    expect(await vm.ensureFreshLocation(null), isFalse);
    expect(vm.state.photos, hasLength(1));
    expect(await vm.ensureFreshLocation(null), isTrue);
    vm.removePhoto(0);

    // Đi chỗ khác thì không mang theo địa chỉ chỗ cũ; đứng nguyên thì giữ.
    vm.setResolvedAddress(21.4, 105, 'Chỗ cũ');
    expect(await vm.ensureFreshLocation(null, force: true), isTrue);
    expect(vm.state.address, 'Chỗ cũ');
    location.lat = 21.2;
    expect(await vm.ensureFreshLocation(null, force: true), isTrue);
    expect(vm.state.address, isNull);

    // Sai số lớn: đứng yên mà GPS nhảy 350 m thì giữ ảnh.
    location.accuracy = 400;
    await vm.fetchCurrentLocation(null);
    expect(await tester.runAsync(vm.takePhotoFromCamera), isTrue);
    location
      ..accuracy = 5
      ..lat = 21.20315;
    expect(await vm.ensureFreshLocation(null, force: true), isTrue);
    expect(vm.state.photos, hasLength(1));
  });

  testWidgets('máy chủ chưa gửi danh sách văn phòng ⇒ app không tự chặn', (tester) async {
    await open(tester);
    vm.selectReason(_vanPhong);
    expect(vm.reasonProblem(), isNull);
    expect(PositionRules.fromJson(const {}).toJson().containsKey('offices'), isFalse);
  });

  test('chặng quãng đường nhận mốc khai báo vị trí', () {
    final e = TravelEndpointModel.fromJson(
        const {'type': 'declaration', 'declaration_id': 5, 'code': '001', 'name': 'Xử lý khiếu nại', 'at': '2026-12-28 10:00:00+07'});
    expect(e.typeLabel, 'Khai báo vị trí');
    expect(e.displayName, 'Xử lý khiếu nại');
    expect(e.displayCode, isNull);
    expect(e.formattedTime, '10:00');
  });
}
