import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/features/customer/data/models/customer_dto.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_entity.dart';
import 'package:vthm_dms/features/route/data/services/route_api_service.dart';
import 'package:vthm_dms/features/route/domain/entities/route_entity.dart';
import 'package:vthm_dms/features/route/presentation/viewmodels/route_view_model.dart';

import '../customer_filter_test.dart' show FakeRouteApiService;
import '../route_filter_day_of_week_test.dart'
    show MockCustomerRepository, FakeGetRouteDetailUseCase, FakeGetTodayVisitsUseCase;

/// Màn Tuyến của nhân viên CÓ tuyến riêng chỉ hiện điểm bán thuộc tuyến của mình (chủ hệ thống chốt 25/11/2026).
///
/// Prod 23–25/11/2026: 6 nhân viên bấm check-in 69 lần vào điểm bán MobiWork GIAO cho họ nhưng nằm trong tuyến người khác
/// (hoặc không tuyến nào) ⇒ server 422 "Điểm bán này không thuộc tuyến nào được giao cho bạn". `/crm/customers/mine` trả
/// điểm được giao ∪ tự tạo ∪ trong tuyến; mảng `routes` của mỗi điểm chỉ gồm tuyến đang hoạt động CỦA người gọi.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  CustomerEntity c(int id, List<int> routeIds, {bool area = false, bool dept = false}) => CustomerEntity(
        id: id,
        code: 'KH$id',
        name: 'Điểm $id',
        address: 'A',
        route: '',
        routeIds: routeIds,
        inCareArea: area,
        inDepartment: dept,
        type: 'Tạp hóa',
        contactPerson: 'X',
        phone: '0900000000',
        status: 'active',
        clientUuid: 'u$id',
      );

  Future<RouteViewModel> build(List<UserRouteEntity> myRoutes, List<CustomerEntity> customers) async {
    final repo = MockCustomerRepository()..customers = customers;
    final vm = RouteViewModel(
      customerRepository: repo,
      getRouteDetailUseCase: FakeGetRouteDetailUseCase(),
      getTodayVisitsUseCase: FakeGetTodayVisitsUseCase(),
      routeApiService: FakeRouteApiService(myRoutes) as RouteApiService,
    );
    await vm.loadRouteDetail();
    return vm;
  }

  test('NV có tuyến riêng: điểm được giao nhưng ngoài tuyến của mình không hiện ở màn Tuyến', () async {
    final vm = await build(
      const [UserRouteEntity(id: 10, name: 'Tuyến Thứ 2'), UserRouteEntity(id: 11, name: 'Tuyến Thứ 3')],
      [c(1, [10]), c(2, [11]), c(3, const []), c(4, const [])],
    );

    expect(vm.state.routeDetail!.dealers.length, 2);
    vm.dispose();
  });

  test('NV không có tuyến riêng: giữ cả danh sách (điểm bán theo phòng, #25830)', () async {
    final vm = await build(const [], [c(1, const []), c(2, const []), c(3, const [])]);

    expect(vm.state.routeDetail!.dealers.length, 3);
    vm.dispose();
  });

  test('Kế hoạch chăm sóc (One #26250): NV có tuyến riêng thấy MỘT danh sách gồm điểm tuyến + điểm khu vực, không còn hàng chọn nguồn', () async {
    final vm = await build(
      const [UserRouteEntity(id: 10, name: 'Tuyến Thứ 2')],
      // 1 trên tuyến · 2 trên tuyến + khu vực · 3,4 chỉ khu vực · 5 được giao ngoài tuyến, ngoài khu vực (bị bỏ như cũ)
      [c(1, [10]), c(2, [10], area: true), c(3, const [], area: true), c(4, const [], area: true), c(5, const [])],
    );

    expect(vm.state.routeDetail!.dealers.length, 4);
    expect(vm.state.routeDetail!.dealers.map((d) => d.name).toSet(), {'Điểm 1', 'Điểm 2', 'Điểm 3', 'Điểm 4'});
    vm.dispose();
  });

  test('NV không có tuyến riêng: điểm khu vực + điểm bán khác đều trong danh sách', () async {
    final vm = await build(const [], [c(1, const []), c(2, const [], area: true), c(3, const [], area: true)]);

    expect(vm.state.routeDetail!.dealers.length, 3);
    vm.dispose();
  });

  test('Trưởng phòng có tuyến riêng: điểm bán của phòng (cờ in_department) giữ lại (chốt 27/11/2026)', () async {
    final vm = await build(
      const [UserRouteEntity(id: 10, name: 'Tuyến Thứ 2')],
      // 1 trên tuyến · 2 của phòng · 3 của phòng + khu vực · 4 được giao ngoài tuyến / phòng (bỏ như cũ)
      [c(1, [10]), c(2, const [], dept: true), c(3, const [], dept: true, area: true), c(4, const [])],
    );

    expect(vm.state.routeDetail!.dealers.length, 3);
    vm.dispose();
  });

  test('CustomerDto bỏ «tuyến ảo» id âm của server, đọc cờ in_department', () {
    final e = CustomerDto.fromJson({
      'id': 9,
      'code': 'X9',
      'name': 'Điểm 9',
      'routes': [
        {'id': 10, 'name': 'Tuyến Thứ 2'},
        {'id': -1, 'name': 'Điểm bán của phòng'},
      ],
      'in_department': true,
    }).toEntity();
    expect(e.routeIds, [10]);
    expect(e.routes, isNot(contains('Điểm bán của phòng')));
    expect(e.inDepartment, isTrue);
  });
}
