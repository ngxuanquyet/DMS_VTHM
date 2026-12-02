import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_dynamic_column.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_entity.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_meta_entity.dart';
import 'package:vthm_dms/features/customer/domain/repositories/customer_repository.dart';
import 'package:vthm_dms/features/route/domain/entities/route_entity.dart';
import 'package:vthm_dms/features/route/domain/usecases/route_usecases.dart';
import 'package:vthm_dms/features/visit/domain/entities/visit_entity.dart';
import 'package:vthm_dms/features/visit/domain/usecases/visit_usecases.dart';

class MockCustomerRepository implements CustomerRepository {
  List<CustomerEntity> customers = [];

  @override
  Future<List<CustomerEntity>> getCustomers({
    int page = 1,
    int perPage = 200,
    String? query,
    bool forceRefresh = false,
  }) async =>
      customers;

  @override
  Future<List<CustomerDynamicColumn>> getDynamicColumns({bool forceRefresh = false}) async => [];

  @override
  Future<CustomerMetaData> getCustomerMeta({bool forceRefresh = false}) async =>
      const CustomerMetaData();

  @override
  Future<CustomerEntity> updateCustomer({
    required int id,
    required Map<String, dynamic> changes,
    String? clientUuid,
  }) async =>
      customers.first;

  @override
  Future<CustomerEntity> createCustomer(Map<String, dynamic> data) async => customers.first;

  @override
  Future<CustomerEntity> getCustomerDetail(int id) async =>
      customers.firstWhere((c) => c.id == id, orElse: () => customers.first);

  @override
  Future<Map<String, dynamic>> getCustomerFormSchema({bool forceRefresh = false}) async => {};

  @override
  Future<Map<String, dynamic>> uploadCustomerPhoto(
    String filePath, {
    String? locationName,
    double? lat,
    double? lng,
  }) async => {};

  @override
  Future<bool> deleteCustomer(int id) async => true;

  @override
  Future<bool> deletePendingCustomer(String clientUuid) async => true;
}

class FakeGetRouteDetailUseCase implements GetRouteDetailUseCase {
  @override
  Future<RouteDetailEntity> call({bool forceRefresh = false}) async {
    return const RouteDetailEntity(
      id: 'active_route',
      title: 'Tất cả tuyến',
      totalDealers: 0,
      completedDealers: 0,
      pendingDealers: 0,
      progressPercent: 0.0,
      dealers: [],
    );
  }
}

class FakeGetTodayVisitsUseCase implements GetTodayVisitsUseCase {
  @override
  Future<List<VisitEntity>> call() async => [];
}

void main() {
  // Lọc màn Tuyến theo thứ đã gỡ (02/12/2026); file giữ lớp giả dùng chung cho test route/* và ca đọc thứ từ tên tuyến
  // (vẫn dùng cho cờ «hôm nay» của điểm bán).
  group('Route Day of Week Tests', () {
    test('CustomerEntity.extractDayOfWeekFromName parses various Vietnamese formats', () {
      expect(CustomerEntity.extractDayOfWeekFromName('Tuyến Thứ 2'), 1);
      expect(CustomerEntity.extractDayOfWeekFromName('T2'), 1);
      expect(CustomerEntity.extractDayOfWeekFromName('T-2'), 1);
      expect(CustomerEntity.extractDayOfWeekFromName('tuyen_t2'), 1);
      expect(CustomerEntity.extractDayOfWeekFromName('Thứ Hai'), 1);

      expect(CustomerEntity.extractDayOfWeekFromName('Tuyến Thứ 3'), 2);
      expect(CustomerEntity.extractDayOfWeekFromName('T3'), 2);

      expect(CustomerEntity.extractDayOfWeekFromName('T4'), 3);
      expect(CustomerEntity.extractDayOfWeekFromName('Thứ Tư'), 3);

      expect(CustomerEntity.extractDayOfWeekFromName('T5'), 4);
      expect(CustomerEntity.extractDayOfWeekFromName('Thứ Năm'), 4);

      expect(CustomerEntity.extractDayOfWeekFromName('T6'), 5);
      expect(CustomerEntity.extractDayOfWeekFromName('Thứ Sáu'), 5);

      expect(CustomerEntity.extractDayOfWeekFromName('Tuyến Thứ 7'), 6);
      expect(CustomerEntity.extractDayOfWeekFromName('T7'), 6);
      expect(CustomerEntity.extractDayOfWeekFromName('tuyen_t7'), 6);
      expect(CustomerEntity.extractDayOfWeekFromName('Thứ Bảy'), 6);

      expect(CustomerEntity.extractDayOfWeekFromName('Chủ Nhật'), 7);
      expect(CustomerEntity.extractDayOfWeekFromName('CN'), 7);
    });
  });
}
