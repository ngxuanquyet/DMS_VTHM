import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/constants/app_constants.dart';
import 'package:vthm_dms/core/database/app_database.dart';
import 'package:vthm_dms/core/network/connectivity_provider.dart';
import 'package:vthm_dms/core/sync/sync_service.dart';
import 'package:vthm_dms/features/position_declaration/data/models/position_declaration_request_model.dart';
import 'package:vthm_dms/features/position_declaration/data/repositories/position_declaration_repository_impl.dart';
import 'package:vthm_dms/features/position_declaration/data/services/position_declaration_api_service.dart';
import 'package:vthm_dms/features/position_declaration/domain/entities/position_declaration_entity.dart';

/// Rà soát 31/12/2026 — khai báo vị trí gửi lúc có mạng:
/// 1. App bị tắt giữa lúc tải ảnh / gửi ⇒ khai báo phải nằm sẵn trong hàng đợi (trước đây chỉ có ở lịch sử, không bao giờ gửi).
/// 2. Tải ảnh lâu ⇒ gửi kèm khoảng chờ để máy chủ lấy giờ BẤM, không lấy giờ nhận (nhân viên có thể đã check-in điểm kế tiếp).
class _Api implements PositionDeclarationApiService {
  _Api(this.onCreate);

  final Future<void> Function() onCreate;
  PositionDeclarationRequestModel? sent;

  @override
  Future<Map<String, dynamic>> createDeclaration(PositionDeclarationRequestModel request) async {
    sent = request;
    await onCreate();
    return {'id': 55, 'declared_at': '2026-12-31T09:00:00+07:00', 'declared_date': '2026-12-31'};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Online extends ConnectivityNotifier {
  _Online() {
    state = const ConnectivityState(isOnline: true);
  }

  @override
  Future<bool> checkConnectivity() async => true;
}

PositionDeclarationEntity _decl(String uuid, {Duration tappedAgo = Duration.zero}) => PositionDeclarationEntity(
      clientUuid: uuid,
      reasonId: 1,
      reasonName: 'Gặp khách',
      lat: 21.0,
      lng: 105.8,
      address: '1 Lê Lợi',
      clientTime: '2026-12-31T09:00:00+07:00',
      createdAtMs: DateTime.now().subtract(tappedAgo).millisecondsSinceEpoch,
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

  PositionDeclarationRepositoryImpl repoWith(_Api api) {
    final provider = Provider((ref) => PositionDeclarationRepositoryImpl(apiService: api, database: db, ref: ref));
    final container = ProviderContainer(overrides: [connectivityProvider.overrideWith((ref) => _Online())]);
    addTearDown(container.dispose);
    return container.read(provider);
  }

  test('đang gửi trực tuyến ⇒ đã có dòng hàng đợi (được giữ, lô đồng bộ không gửi song song); gửi xong ⇒ done, một dòng nhật ký', () async {
    SyncQueueEntry? during;
    var held = false;
    final repo = repoWith(_Api(() async {
      during = await db.getEntryByClientUuid('d-1');
      held = during != null && SyncService.isHeldForOnline(during!.id);
    }));

    final out = await repo.submitDeclaration(_decl('d-1'));

    expect(during?.state, 'pending', reason: 'app chết lúc này thì lần mở sau hàng đợi gửi tiếp');
    expect(during?.ownerUserId, 7);
    expect(held, isTrue);
    expect(out.isSynced, isTrue);
    final row = await db.getEntryByClientUuid('d-1');
    expect(row?.state, 'done');
    expect(row?.serverId, 55);
    expect(SyncService.isHeldForOnline(row!.id), isFalse);
    expect(await db.countPendingSync(), 0);
    final logs = await db.select(db.syncSentLogs).get();
    expect(logs.where((l) => l.clientUuid == 'd-1'), hasLength(1));
  });

  test('gửi ngay ⇒ gói trực tuyến; tải ảnh lâu ⇒ kèm khoảng chờ tính từ lúc BẤM', () async {
    final fast = _Api(() async {});
    await repoWith(fast).submitDeclaration(_decl('d-2'));
    expect(fast.sent!.toJson()['is_offline_sync'], isNot(true));
    expect(fast.sent!.toJson().containsKey('queued_seconds'), isFalse);

    final slow = _Api(() async {});
    await repoWith(slow).submitDeclaration(_decl('d-3', tappedAgo: const Duration(minutes: 4)));
    expect(slow.sent!.toJson()['is_offline_sync'], isTrue);
    expect(slow.sent!.toJson()['queued_seconds'], inInclusiveRange(238, 250));
  });
}
