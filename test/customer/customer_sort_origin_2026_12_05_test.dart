import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/map/goong_models.dart';
import 'package:vthm_dms/core/map/goong_providers.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_entity.dart';
import 'package:vthm_dms/features/customer/presentation/viewmodels/customer_view_model.dart';

import '../customer_filter_test.dart' show FakeCustomerRepository;

/// #26462 — màn Điểm bán xếp theo khoảng cách: (1) chỉ xếp lại khi lệch ≥ 200 m / bấm «Định vị» (như màn Tuyến),
/// (2) điểm không toạ độ giữ thứ tự gốc (List.sort không ổn định > 32 phần tử).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  CustomerEntity c(int id, {double? lat, double? lng}) => CustomerEntity(
        id: id,
        code: 'KH$id',
        name: 'Điểm $id',
        type: '',
        route: '',
        address: '',
        contactPerson: '',
        phone: '',
        lat: lat,
        lng: lng,
      );

  group('gốc xếp theo khoảng cách', () {
    test('lệch dưới 200 m không đổi gốc; từ 200 m đổi; force luôn đổi', () {
      final n = CustomerSortOriginNotifier();
      const a = GoongLatLng(21.0, 105.8);
      n.offer(a);
      expect(n.state, a);
      n.offer(const GoongLatLng(21.0009, 105.8)); // ~100 m
      expect(n.state, a, reason: 'lỗi cũ: mỗi lần GPS mới là xếp lại');
      const far = GoongLatLng(21.003, 105.8); // ~330 m
      n.offer(far);
      expect(n.state, far);
      const near = GoongLatLng(21.0031, 105.8);
      n.offer(near, force: true);
      expect(n.state, near);
    });
  });

  test('điểm không toạ độ giữ đúng thứ tự gốc, xếp sau điểm có toạ độ', () async {
    final noCoords = [for (var i = 1; i <= 60; i++) c(i)];
    final repo = FakeCustomerRepository()
      ..customers = [...noCoords, c(100, lat: 21.01, lng: 105.8), c(101, lat: 21.001, lng: 105.8)];
    final vm = CustomerViewModel(repo);
    await vm.loadCustomers();
    final container = ProviderContainer(overrides: [
      customerViewModelProvider.overrideWith((ref) => vm),
      currentPointProvider.overrideWith((ref) async => const GoongLatLng(21.0, 105.8)),
    ]);
    addTearDown(container.dispose);
    await container.read(currentPointProvider.future);
    container.read(customerSortOriginProvider);
    await Future<void>.delayed(Duration.zero);

    final list = container.read(filteredCustomersProvider);
    final ids = list.map((e) => e.customer.id).toList();
    expect(ids.take(2), [101, 100]);
    final order = ids.skip(2).toList();
    expect(order, [for (final x in noCoords) x.id], reason: 'lỗi cũ: nhóm không toạ độ bị xáo');
  });
}
