import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/database/app_database.dart';
import 'package:vthm_dms/features/customer/data/datasources/customer_local_data_source.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_entity.dart';
import 'package:vthm_dms/features/customer/presentation/viewmodels/customer_view_model.dart';
import 'package:vthm_dms/features/route/presentation/viewmodels/route_view_model.dart';

import '../route_filter_day_of_week_test.dart' show MockCustomerRepository, FakeGetRouteDetailUseCase, FakeGetTodayVisitsUseCase;

/// Giật khi đồng bộ (28/12/2026): ghi điểm bán theo lô, đọc danh sách có nhường luồng giao diện, không tải danh sách hai lần.
class _Repo extends MockCustomerRepository {
  final forced = <bool>[];

  @override
  Future<List<CustomerEntity>> getCustomers({int page = 1, int perPage = 100, bool forceRefresh = false}) async {
    forced.add(forceRefresh);
    return customers;
  }
}

/// Lượt làm mới chờ [gate]; lượt thường trả ngay bản đang có.
class _GatedRepo extends MockCustomerRepository {
  final gate = Completer<void>();

  @override
  Future<List<CustomerEntity>> getCustomers({int page = 1, int perPage = 100, bool forceRefresh = false}) async {
    if (forceRefresh) await gate.future;
    return customers;
  }
}

CustomerEntity _c(int id, {String? code, String? uuid, String name = 'Điểm'}) => CustomerEntity(
      id: id,
      code: code ?? 'KH$id',
      name: name,
      address: 'A',
      route: 'T1',
      type: 'Tạp hóa',
      contactPerson: 'X',
      phone: '0900000000',
      status: 'active',
      clientUuid: uuid,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late CustomerLocalDataSource local;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory(), 1);
    local = CustomerLocalDataSource(db);
  });
  tearDown(() => db.close());

  Future<void> seed(String uuid, {int? id, String code = '', int owner = 1, String sync = 'synced'}) =>
      db.into(db.localCustomers).insert(LocalCustomersCompanion.insert(
            clientUuid: uuid,
            id: Value(id),
            code: Value(code),
            name: 'cũ',
            nameUnaccent: 'cu',
            address: '',
            contactPerson: '',
            phone: '',
            syncStatus: Value(sync),
            ownerUserId: Value(owner),
          ));

  test('ghi theo lô: khớp dòng có sẵn theo id, rồi mã, rồi uuid; dọn dòng thừa cùng id', () async {
    await seed('a', id: 1);
    await seed('a-thua', id: 1);
    await seed('b', code: 'KH2');
    await seed('c');
    await local.cacheRemoteCustomers([_c(1, name: 'mới 1'), _c(2, name: 'mới 2'), _c(3, uuid: 'c', name: 'mới 3'), _c(4)]);
    final rows = await db.select(db.localCustomers).get();
    expect({for (final r in rows) r.clientUuid: (r.id, r.name)},
        {'a': (1, 'mới 1'), 'b': (2, 'mới 2'), 'c': (3, 'mới 3'), 'server_4': (4, 'Điểm')});
  });

  test('khoá thuộc dòng chờ gửi của tài khoản khác: không đè, và dòng sau cùng id trong lô vẫn được ghi', () async {
    await seed('x', owner: 9, sync: 'pending');
    await local.cacheRemoteCustomers([_c(5, uuid: 'x', name: 'trùng khoá'), _c(5, name: 'ghi được')]);
    final rows = await db.select(db.localCustomers).get();
    expect({for (final r in rows) r.clientUuid: (r.ownerUserId, r.name)}, {'x': (9, 'cũ'), 'server_5': (1, 'ghi được')});
  });

  test('đọc danh sách dài nhường luồng giao diện giữa chừng', () async {
    await local.cacheRemoteCustomers([for (var i = 1; i <= 300; i++) _c(i)]);
    // Đếm nhịp event loop chen vào được trong lúc đọc: làm một mạch thì chỉ có vài nhịp chờ DB.
    var turns = 0;
    var running = true;
    void tick() {
      if (!running) return;
      turns++;
      Timer.run(tick);
    }

    Timer.run(tick);
    expect((await local.getLocalCustomers()).length, 300);
    running = false;
    expect(turns, greaterThanOrEqualTo(5));
  });

  test('điểm bán được sửa giữa lúc đang đọc danh sách ⇒ trả bản đã sửa, không trả ảnh chụp cũ', () async {
    await local.cacheRemoteCustomers([for (var i = 1; i <= 300; i++) _c(i)]);
    final reading = local.getLocalCustomers();
    // Chờ đọc xong dòng, đang giải mã dở.
    await db.customSelect('SELECT 1').get();
    await Future<void>.delayed(Duration.zero);
    await local.cacheRemoteCustomers([_c(10, name: 'vừa sửa')], localEdit: true);
    expect((await reading).singleWhere((c) => c.id == 10).name, 'vừa sửa');
  });

  test('lệnh ghi thẳng vào bảng (hàng đợi đồng bộ) xong trong lúc đang đọc ⇒ đọc lại', () async {
    await local.cacheRemoteCustomers([for (var i = 1; i <= 300; i++) _c(i)]);
    final reading = local.getLocalCustomers();
    await db.customSelect('SELECT 1').get();
    await (db.update(db.localCustomers)..where((t) => t.id.equals(10))).write(const LocalCustomersCompanion(name: Value('máy chủ trả')));
    expect((await reading).singleWhere((c) => c.id == 10).name, 'máy chủ trả');
  });

  test('lượt làm mới bị lượt mới hơn thay thế ⇒ tín hiệu có bản mới KHÔNG mất, màn vẫn lên bản mới', () async {
    final repo = _GatedRepo()..customers = [_c(1)];
    final vm = CustomerViewModel(repo);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final refresh = vm.loadCustomers(isRefresh: true); // đang tải
    await vm.loadCustomers(); // lượt mới hơn, đọc bản cũ
    repo.customers = [_c(1), _c(2)];
    await vm.loadCustomers(silent: true); // tải xong, báo màn
    repo.gate.complete();
    await refresh;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // ignore: deprecated_member_use
    expect(vm.debugState.allCustomers.length, 2);
    vm.dispose();
  });

  test('Trang chủ đồng bộ: bước tuyến đọc từ máy, KHÔNG tải lại danh sách vừa tải; làm mới riêng màn Tuyến vẫn tải', () async {
    final repo = _Repo()..customers = [_c(1)];
    final vm = RouteViewModel(
      customerRepository: repo,
      getRouteDetailUseCase: FakeGetRouteDetailUseCase(),
      getTodayVisitsUseCase: FakeGetTodayVisitsUseCase(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    repo.forced.clear();
    await vm.loadRouteDetail(isRefresh: true, customersJustRefreshed: true);
    expect(repo.forced, [false]);
    repo.forced.clear();
    await vm.loadRouteDetail(isRefresh: true);
    expect(repo.forced, [true]);
    vm.dispose();
  });
}
