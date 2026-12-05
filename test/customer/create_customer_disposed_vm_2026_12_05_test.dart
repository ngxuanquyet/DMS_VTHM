import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_entity.dart';
import 'package:vthm_dms/features/customer/presentation/viewmodels/customer_view_model.dart';

import '../customer_filter_test.dart' show FakeCustomerRepository;

/// #26462 — màn Thêm điểm bán gọi `ref.read(customerViewModelProvider.notifier).createCustomer` khi tab Điểm bán chưa
/// mở: provider autoDispose huỷ VM trong lúc chờ ⇒ `state =` sau dispose ném (bản debug/test) dù điểm bán đã tạo xong.
void main() {
  test('VM đã huỷ trong lúc tạo ⇒ vẫn trả điểm bán vừa tạo, không ném', () async {
    const created = CustomerEntity(
        id: 9, code: 'KH9', name: 'Mới', type: '', route: '', address: '', contactPerson: '', phone: '');
    final repo = FakeCustomerRepository()..customers = [created];
    final vm = CustomerViewModel(repo);
    final f = vm.createCustomer({'name': 'Mới'});
    vm.dispose();
    expect((await f).id, 9, reason: 'lỗi cũ: Bad state — notifier đã dispose');
  });
}
