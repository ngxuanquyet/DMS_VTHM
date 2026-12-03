// ignore_for_file: invalid_use_of_protected_member
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/errors/app_exceptions.dart';
import 'package:vthm_dms/core/rules/mobile_rules_model.dart';
import 'package:vthm_dms/features/forms/data/models/market_form_submission_model.dart';
import 'package:vthm_dms/features/forms/domain/entities/market_form_entity.dart';
import 'package:vthm_dms/features/forms/domain/repositories/forms_repository.dart';
import 'package:vthm_dms/features/forms/domain/usecases/get_available_forms_usecase.dart';
import 'package:vthm_dms/features/route/domain/usecases/route_usecases.dart';
import 'package:vthm_dms/features/route/presentation/viewmodels/route_view_model.dart';
import 'package:vthm_dms/features/visit/domain/entities/visit_entity.dart';
import 'package:vthm_dms/features/visit/domain/entities/visit_requirements_entity.dart';
import 'package:vthm_dms/features/visit/domain/usecases/visit_usecases.dart';

import 'visit_module_test.dart' show FakeRouteRepository, FakeVisitRepository;

/// #25195 (03/12/2026): lượt check-in TRỰC TUYẾN chưa nhận được điều kiện check-out của server (mất mạng ngay sau check-in)
/// ⇒ thời gian tối thiểu còn lại tính theo giờ check-in, không rơi về nguyên `min_duration_minutes`.
class _FormsRepo implements FormsRepository {
  @override
  Future<List<MarketFormConfigEntity>> getAvailableForms({required String kind, int? customerId}) async => const [];
  @override
  Future<MarketFormSubmitResult> submitForm(MarketFormSubmissionModel submission, {bool isOffline = false}) =>
      throw UnimplementedError();
  @override
  Future<dynamic> uploadPhoto(dynamic file) => throw UnimplementedError();
}

class _OfflineRequirementsRepo extends FakeVisitRepository {
  _OfflineRequirementsRepo() : super([]);
  @override
  Future<VisitRequirementsEntity> getRequirements(int visitId, {String? visitResult}) async =>
      throw const NetworkException();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  CheckInViewModel vmWith(DateTime checkinAt) {
    final visitRepo = _OfflineRequirementsRepo();
    final routeRepo = FakeRouteRepository();
    final vm = CheckInViewModel(
      getDealerCheckinUseCase: GetDealerCheckinUseCase(routeRepo),
      checkoutDealerUseCase: CheckoutDealerUseCase(routeRepo),
      getAvailableFormsUseCase: GetAvailableFormsUseCase(_FormsRepo()),
      checkinUseCase: CheckinUseCase(visitRepo),
      checkoutUseCase: CheckoutUseCase(visitRepo),
      getVisitRequirementsUseCase: GetVisitRequirementsUseCase(visitRepo),
      uploadVisitPhotoUseCase: UploadVisitPhotoUseCase(visitRepo),
      deleteVisitPhotoUseCase: DeleteVisitPhotoUseCase(visitRepo),
      cancelVisitUseCase: CancelVisitUseCase(visitRepo),
      visitRepository: visitRepo,
    );
    vm.state = vm.state.copyWith(
      visitId: 5001,
      visitResult: 'visited',
      visitEntity: VisitEntity(id: 5001, customerId: 101, customerName: 'Đại lý A', checkinAt: checkinAt),
    );
    return vm;
  }

  test('máy chạy NHANH 8 phút so với server (checkinAt server trông như 8 phút trước), chưa biết lúc nhận phản hồi '
      '⇒ KHÔNG cho check-out sớm: còn đủ thời gian tối thiểu', () async {
    final vm = vmWith(DateTime.now().subtract(const Duration(minutes: 8)));
    expect(vm.state.requirements, isNull);
    await vm.refreshRequirements(rules: const MobileRules());
    expect(vm.state.requirements!.secondsRemaining, inInclusiveRange(295, 300));
    vm.dispose();
  });

  group('hàm thuần minDurationSecondsWithoutRequirements', () {
    final now = DateTime(2026, 12, 3, 10);

    test('nhận phản hồi check-in 3 phút trước, luật 5 phút ⇒ còn 120 giây (tính từ lúc nhận, không đếm lại từ đầu)', () {
      expect(
        CheckInViewModel.minDurationSecondsWithoutRequirements(
          receivedAt: now.subtract(const Duration(minutes: 3)),
          checkinAt: now.subtract(const Duration(minutes: 3, seconds: 2)),
          minDurationMinutes: 5,
          now: now,
        ),
        120,
      );
    });

    test('đồng hồ máy NHANH 8 phút (checkinAt server lùi 8 phút) ⇒ không ngắn hơn min tính từ lúc nhận phản hồi', () {
      expect(
        CheckInViewModel.minDurationSecondsWithoutRequirements(
          receivedAt: now.subtract(const Duration(seconds: 1)),
          checkinAt: now.subtract(const Duration(minutes: 8)),
          minDurationMinutes: 5,
          now: now,
        ),
        299,
      );
    });

    test('đồng hồ máy CHẬM (checkinAt server muộn hơn lúc nhận) ⇒ lấy mốc muộn hơn', () {
      expect(
        CheckInViewModel.minDurationSecondsWithoutRequirements(
          receivedAt: now.subtract(const Duration(minutes: 3)),
          checkinAt: now.add(const Duration(minutes: 1)),
          minDurationMinutes: 5,
          now: now,
        ),
        360,
      );
    });

    test('chưa biết lúc nhận phản hồi ⇒ đủ thời gian tối thiểu (bảo thủ như trước)', () {
      expect(
        CheckInViewModel.minDurationSecondsWithoutRequirements(
          receivedAt: null,
          checkinAt: now.subtract(const Duration(minutes: 30)),
          minDurationMinutes: 5,
          now: now,
        ),
        300,
      );
    });

    test('đã quá thời gian tối thiểu ⇒ 0', () {
      expect(
        CheckInViewModel.minDurationSecondsWithoutRequirements(
          receivedAt: now.subtract(const Duration(minutes: 30)),
          checkinAt: now.subtract(const Duration(minutes: 30)),
          minDurationMinutes: 5,
          now: now,
        ),
        0,
      );
    });
  });
}
