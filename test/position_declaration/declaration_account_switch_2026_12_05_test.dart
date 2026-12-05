import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/constants/app_constants.dart';
import 'package:vthm_dms/core/database/app_database.dart';
import 'package:vthm_dms/core/errors/app_exceptions.dart';
import 'package:vthm_dms/core/network/api_client.dart';
import 'package:vthm_dms/core/network/connectivity_provider.dart';
import 'package:vthm_dms/features/position_declaration/data/repositories/position_declaration_repository_impl.dart';
import 'package:vthm_dms/features/position_declaration/data/services/position_declaration_api_service.dart';
import 'package:vthm_dms/features/position_declaration/domain/entities/position_declaration_entity.dart';

/// Rà soát 05/12/2026 — máy dùng chung: A gửi khai báo lúc sóng yếu, chưa xong thì đăng xuất, B đăng nhập; lần gửi trực
/// tuyến hỏng tạm ⇒ khai báo của A xếp hàng dưới tên B (chủ hàng đợi = người đăng nhập lúc xếp) và gửi bằng token của B.

/// Lệnh gửi: chạy [beforeFail] (vd đổi người đăng nhập) rồi trả lỗi tạm 503.
class _ApiClient implements ApiClient {
  final Future<void> Function() beforeFail;
  _ApiClient(this.beforeFail);

  @override
  dynamic noSuchMethod(Invocation invocation) async {
    await beforeFail();
    throw const ServerException('Đang đổi bản', 503);
  }
}

class _Online extends ConnectivityNotifier {
  _Online() {
    state = const ConnectivityState(isOnline: true);
  }

  @override
  Future<bool> checkConnectivity() async => true;
}

PositionDeclarationEntity _decl(String uuid) => PositionDeclarationEntity(
      clientUuid: uuid,
      reasonId: 1,
      lat: 21.0,
      lng: 105.8,
      address: '1 Lê Lợi',
      clientTime: '2026-12-05T09:00:00+07:00',
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({AppConstants.keyUserData: jsonEncode({'id': 7})});
    db = AppDatabase(NativeDatabase.memory(), 1);
    await db.setOwner(7);
  });
  tearDown(() async => db.close());

  PositionDeclarationRepositoryImpl repoWith(Future<void> Function() beforeFail) {
    final provider = Provider((ref) => PositionDeclarationRepositoryImpl(
          apiService: PositionDeclarationApiService(_ApiClient(beforeFail)),
          database: db,
          ref: ref,
        ));
    final container = ProviderContainer(overrides: [connectivityProvider.overrideWith((ref) => _Online())]);
    addTearDown(container.dispose);
    return container.read(provider);
  }

  test('đổi người giữa lúc gửi ⇒ xếp hàng dưới tên NGƯỜI BẤM (7), người sau (8) không thấy, không mất khai báo', () async {
    final repo = repoWith(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(AppConstants.keyUserData, jsonEncode({'id': 8}));
      await db.setOwner(8);
    });

    await repo.submitDeclaration(_decl('d-a'));
    expect((await db.getEntryByClientUuid('d-a'))?.ownerUserId, 7, reason: 'lỗi cũ: xếp hàng với chủ = 8, gửi bằng token của 8');
    expect((await db.getPendingQueueEntries(force: true)).where((e) => e.clientUuid == 'd-a'), isEmpty,
        reason: 'hàng đợi của 8 không gửi khai báo của 7');
    expect(await repo.getLocalDeclarations(), isEmpty, reason: 'lịch sử của 8 không có khai báo của 7');
  });

  test('người bấm tự đăng xuất kèm XOÁ dữ liệu rồi người sau đăng nhập ⇒ bỏ khai báo, không xếp hàng (review vòng 2)', () async {
    final repo = repoWith(() async {
      expect(await db.clearUserData(), isTrue);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(AppConstants.keyUserData, jsonEncode({'id': 8}));
      await db.setOwner(8); // cờ «đã xoá kể từ lần đăng nhập» về false ở đây
    });

    await expectLater(repo.submitDeclaration(_decl('d-c')), throwsA(isA<AppException>()));
    expect(await db.getEntryByClientUuid('d-c'), isNull, reason: 'lỗi cũ: vẫn xếp dưới tên 7 dù 7 đã chọn xoá');
  });

  test('không đổi người ⇒ xếp hàng, chủ dòng = người bấm', () async {
    final repo = repoWith(() async {});
    final out = await repo.submitDeclaration(_decl('d-b'));
    expect(out.syncStatus, 'pending');
    expect((await db.getEntryByClientUuid('d-b'))?.ownerUserId, 7);
  });
}
