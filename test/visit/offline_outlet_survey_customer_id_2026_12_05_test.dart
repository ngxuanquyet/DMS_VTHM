import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_entity.dart';
import 'package:vthm_dms/features/forms/domain/usecases/get_available_forms_usecase.dart';
import 'package:vthm_dms/features/route/domain/usecases/route_usecases.dart';
import 'package:vthm_dms/features/route/presentation/screens/check_in_screen.dart';
import 'package:vthm_dms/features/route/presentation/viewmodels/route_view_model.dart';
import 'package:vthm_dms/features/visit/domain/entities/visit_entity.dart';
import 'package:vthm_dms/features/visit/domain/usecases/visit_usecases.dart';

import 'visit_closed_photo_rule_test.dart' show FakeFormsRepository, FakeRouteRepository, FakeVisitRepository;

/// Rà soát 05/12/2026 — điểm bán TẠO NGOẠI TUYẾN (id 0 trong máy) + check-in ngoại tuyến, có mạng lại hàng đợi đẩy lên
/// xong rồi mới mở phiếu: ô điểm bán khoá = 0, lượt đã có mã ⇒ phiếu gửi thẳng, server 422, kẹt check-out.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('surveyCustomerIdOf', () {
    test('điểm bán đã nạp mang id 0 ⇒ lấy id server của lượt (lỗi cũ: dừng ở 0)', () {
      expect(surveyCustomerIdOf(customerId: 0, visitCustomerId: 812, dealerId: 'OFF-123'), 812);
    });
    test('điểm bán có id server ⇒ dùng id đó', () {
      expect(surveyCustomerIdOf(customerId: 55, visitCustomerId: 812), 55);
    });
    test('điểm bán tạo ngoại tuyến, lượt chưa có id điểm bán ⇒ 0, KHÔNG đọc số trong mã tạm', () {
      expect(surveyCustomerIdOf(customerId: 0, visitCustomerId: 0, dealerId: 'OFF-20261205'), 0);
    });
    test('chưa nạp điểm bán ⇒ số trong dealer.id', () {
      expect(surveyCustomerIdOf(dealerId: 'C-77'), 77);
    });
  });

  test('syncServerVisitId gán id server cho điểm bán tạo ngoại tuyến trong state', () {
    final repo = FakeVisitRepository([]);
    final vm = CheckInViewModel(
      getDealerCheckinUseCase: GetDealerCheckinUseCase(FakeRouteRepository()),
      checkoutDealerUseCase: CheckoutDealerUseCase(FakeRouteRepository()),
      getAvailableFormsUseCase: GetAvailableFormsUseCase(FakeFormsRepository()),
      checkinUseCase: CheckinUseCase(repo),
      checkoutUseCase: CheckoutUseCase(repo),
      getVisitRequirementsUseCase: GetVisitRequirementsUseCase(repo),
      uploadVisitPhotoUseCase: UploadVisitPhotoUseCase(repo),
      deleteVisitPhotoUseCase: DeleteVisitPhotoUseCase(repo),
      cancelVisitUseCase: CancelVisitUseCase(repo),
      visitRepository: repo,
    );
    const offlineCustomer =
        CustomerEntity(
        id: 0, code: 'OFF-1', name: 'Tạp hoá A', type: '', route: '', address: '', contactPerson: '', phone: '',
        clientUuid: 'cu-1');
    vm.state = vm.state.copyWith(
      visitId: -3,
      customer: offlineCustomer,
      visitEntity: VisitEntity(id: -3, customerId: 0, customerName: 'Tạp hoá A', clientUuid: 'v-1'),
    );

    vm.syncServerVisitId(901, clientUuid: 'v-1', customerId: 812);

    expect(vm.state.visitId, 901);
    expect(vm.state.visitEntity?.customerId, 812);
    expect((vm.state.customer as CustomerEntity).id, 812, reason: 'lỗi cũ: điểm bán trong state giữ id 0');
    expect((vm.state.customer as CustomerEntity).name, 'Tạp hoá A');
  });
}
