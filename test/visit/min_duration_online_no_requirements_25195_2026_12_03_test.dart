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

  test('check-in 3 phút trước, luật 5 phút ⇒ còn ~120 giây, không phải 300', () async {
    final vm = vmWith(DateTime.now().subtract(const Duration(minutes: 3)));
    expect(vm.state.requirements, isNull);
    await vm.refreshRequirements(rules: const MobileRules());
    expect(vm.state.requirements!.secondsRemaining, inInclusiveRange(110, 120));
    vm.dispose();
  });

  test('check-in đã quá thời gian tối thiểu ⇒ 0, không chặn vì thời gian', () async {
    final vm = vmWith(DateTime.now().subtract(const Duration(minutes: 30)));
    await vm.refreshRequirements(rules: const MobileRules());
    expect(vm.state.requirements!.secondsRemaining, 0);
    expect(vm.state.requirements!.blockers.where((b) => b.contains('ở lại thêm')), isEmpty);
    vm.dispose();
  });
}
