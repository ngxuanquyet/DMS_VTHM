// ignore_for_file: prefer_initializing_formals
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/database/database_provider.dart';
import '../../../../core/errors/app_exceptions.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/connectivity_provider.dart';
import '../../../../core/sync/sync_service.dart';
import '../../../../core/utils/account_key.dart';
import '../../../../core/utils/offline_photo_store.dart';
import '../../../../core/utils/system_clock.dart';
import '../../domain/entities/position_declaration_entity.dart';
import '../../domain/entities/position_reason_entity.dart';
import '../../domain/repositories/position_declaration_repository.dart';
import '../models/position_declaration_request_model.dart';
import '../services/position_declaration_api_service.dart';

final positionDeclarationApiServiceProvider =
    Provider<PositionDeclarationApiService>((ref) {
  return PositionDeclarationApiService(ref.read(apiClientProvider));
});

final positionDeclarationRepositoryProvider =
    Provider<PositionDeclarationRepository>((ref) {
  return PositionDeclarationRepositoryImpl(
    apiService: ref.read(positionDeclarationApiServiceProvider),
    database: ref.read(appDatabaseProvider),
    ref: ref,
  );
});

class PositionDeclarationRepositoryImpl implements PositionDeclarationRepository {
  final PositionDeclarationApiService _apiService;
  final AppDatabase _database;
  final Ref _ref;

  static const String _reasonsCacheKey = 'pos_reasons_active_cache';

  /// Gửi trễ hơn chừng này (giây) so với lúc bấm thì gửi kèm khoảng chờ. Ngưỡng kỹ thuật: dưới mức này giờ nhận ≈ giờ bấm.
  static const int _lateAfterSeconds = 10;

  PositionDeclarationRepositoryImpl({
    required PositionDeclarationApiService apiService,
    required AppDatabase database,
    required Ref ref,
  })  : _apiService = apiService,
        _database = database,
        _ref = ref;

  bool get _isOnline => _ref.read(connectivityProvider).isOnline;

  @override
  Future<List<PositionReasonEntity>> getActiveReasons({
    bool forceRefresh = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    if (!forceRefresh) {
      final cachedJson = prefs.getString(_reasonsCacheKey);
      if (cachedJson != null && cachedJson.isNotEmpty) {
        try {
          final list = jsonDecode(cachedJson) as List<dynamic>;
          final cachedReasons = list
              .whereType<Map<String, dynamic>>()
              .map((e) => PositionReasonEntity.fromJson(e))
              .toList();
          if (cachedReasons.isNotEmpty) {
            // Nếu có kết nối mạng, tải ngầm làm mới cache
            if (_isOnline) {
              _fetchAndCacheReasons(prefs);
            }
            return cachedReasons;
          }
        } catch (_) {}
      }
    }

    if (_isOnline) {
      return await _fetchAndCacheReasons(prefs);
    } else {
      // Khi offline, đọc từ cache
      final cachedJson = prefs.getString(_reasonsCacheKey);
      if (cachedJson != null && cachedJson.isNotEmpty) {
        try {
          final list = jsonDecode(cachedJson) as List<dynamic>;
          return list
              .whereType<Map<String, dynamic>>()
              .map((e) => PositionReasonEntity.fromJson(e))
              .toList();
        } catch (_) {}
      }
      return const [];
    }
  }

  Future<List<PositionReasonEntity>> _fetchAndCacheReasons(
    SharedPreferences prefs,
  ) async {
    try {
      final reasons = await _apiService.getActiveReasons();
      if (reasons.isNotEmpty) {
        final jsonStr = jsonEncode(reasons.map((e) => e.toJson()).toList());
        await prefs.setString(_reasonsCacheKey, jsonStr);
      } else {
        await prefs.remove(_reasonsCacheKey);
      }
      return reasons;
    } catch (e) {
      debugPrint('[PositionDeclarationRepo] Lỗi tải danh mục lý do: $e');
      // Trả lại cache nếu có
      final cachedJson = prefs.getString(_reasonsCacheKey);
      if (cachedJson != null && cachedJson.isNotEmpty) {
        final list = jsonDecode(cachedJson) as List<dynamic>;
        return list
            .whereType<Map<String, dynamic>>()
            .map((e) => PositionReasonEntity.fromJson(e))
            .toList();
      }
      rethrow;
    }
  }

  @override
  Future<String> uploadPhoto(File file) async {
    final res = await _apiService.uploadPhoto(file);
    return res.token;
  }

  @override
  Future<PositionDeclarationEntity> submitDeclaration(
    PositionDeclarationEntity declaration,
  ) async {
    // 0. Ảnh chụp nằm ở thư mục tạm của camera (image_picker) — hệ điều hành dọn trước khi có mạng là khai báo chết vì
    // "mất ảnh". Chép vào chỗ lưu lâu dài TRƯỚC khi lưu / xếp hàng, cùng luật ảnh viếng thăm / chấm công / điểm bán.
    if (declaration.localPhotoPaths.isNotEmpty) {
      declaration = declaration.copyWith(
        localPhotoPaths: await OfflinePhotoStore.persist(
          declaration.localPhotoPaths,
          dirName: 'offline_declaration_photos',
          prefix: declaration.clientUuid,
          throwOnError: true,
        ),
      );
    }

    // Chốt tài khoản LÚC BẤM: tải nhiều ảnh lúc sóng yếu kéo dài vài phút — người bấm đăng xuất, người khác đăng nhập
    // thì khai báo KHÔNG được gửi / xếp hàng dưới tên người sau (cùng rào chấm công, rà soát 05/12/2026).
    final prefs = await SharedPreferences.getInstance();
    final accountKeyAtStart = declarationsListKey(prefs);
    final ownerAtStart = _database.ownerOrLastUserId;
    bool accountChanged() {
      final current = declarationsListKey(prefs);
      return current != null && current != accountKeyAtStart;
    }

    // 1. Lưu bản ghi cục bộ ở trạng thái pending trước
    await saveLocalDeclaration(declaration);

    // Ghi hàng đợi TRƯỚC khi gửi (giữ cho lượt này — lô đồng bộ bỏ qua, cùng cách ảnh viếng thăm): tải ảnh lúc sóng yếu kéo dài
    // vài phút, app bị tắt giữa chừng thì lần mở sau hàng đợi gửi tiếp. Máy chủ khử trùng theo client_uuid.
    final outboxId = await _enqueueOfflineDeclaration(declaration, ownerUserId: ownerAtStart);
    SyncService.holdForOnline(outboxId);
    try {
      return await _sendOrLeaveQueued(
        declaration,
        outboxId: outboxId,
        accountChanged: accountChanged,
        ownerKnown: ownerAtStart != null,
      );
    } finally {
      SyncService.releaseOnline(outboxId);
    }
  }

  /// Gửi trực tuyến khai báo đã nằm ở dòng hàng đợi [outboxId]: xong thì đánh dấu đã gửi, bị từ chối hẳn thì bỏ dòng, lỗi tạm thì
  /// để nguyên cho hàng đợi.
  Future<PositionDeclarationEntity> _sendOrLeaveQueued(
    PositionDeclarationEntity declaration, {
    required int outboxId,
    required bool Function() accountChanged,
    required bool ownerKnown,
  }) async {
    // Bỏ dòng mà GIỮ tệp ảnh (khác `deleteEntry`): lịch sử khai báo còn trỏ tới ảnh.
    Future<void> dropOutbox() =>
        (_database.delete(_database.syncQueueEntries)..where((t) => t.id.equals(outboxId))).go();

    // Check-out / huỷ của lượt trước còn nằm hàng đợi ⇒ máy chủ vẫn coi lượt đó đang mở và từ chối khai báo TRỰC TUYẾN. Đẩy chúng đi
    // trước; chưa đi hết thì khai báo vào hàng đợi — gói ngoại tuyến máy chủ nhận luôn (màn khai báo đã chặn lượt đang mở trên máy).
    final canSendNow = _isOnline &&
        (!await _database.hasOpenVisitLifecycleEntries() || await _ref.read(syncServiceProvider).flushVisitLifecycle());

    // 2. Nếu đang online -> Cố gắng tải ảnh & gửi trực tiếp
    if (canSendNow) {
      try {
        final tokens = List<String>.from(declaration.photoTokens);

        // Upload các ảnh cục bộ chưa có token
        for (final path in declaration.localPhotoPaths) {
          final file = File(path);
          if (await file.exists()) {
            final token = await uploadPhoto(file);
            if (!tokens.contains(token)) {
              tokens.add(token);
            }
          }
        }

        // Tải ảnh lâu ⇒ gửi như gói xếp hàng: máy chủ lấy giờ BẤM thay cho giờ nhận, và không từ chối vì nhân viên đã check-in điểm kế
        // tiếp trong lúc chờ (màn khai báo đã chặn lượt mở lúc bấm).
        await SystemClock.refresh();
        final row = await _database.getEntryById(outboxId);
        final waitedSeconds = row == null
            ? null
            : SystemClock.calculateQueuedSeconds(createdElapsedMs: row.createdElapsed, entryBootId: row.bootId);
        final late = (waitedSeconds ?? 0) >= _lateAfterSeconds;

        final request = PositionDeclarationRequestModel(
          reasonId: declaration.reasonId,
          outletId: declaration.outletId,
          lat: declaration.lat,
          lng: declaration.lng,
          photoTokens: tokens,
          title: declaration.title,
          address: declaration.address,
          accuracyM: declaration.accuracyM,
          note: declaration.note,
          isMockLocation: declaration.isMockLocation,
          clientUuid: declaration.clientUuid,
          clientTime: declaration.clientTime,
          isOfflineSync: late,
          queuedSeconds: late ? waitedSeconds : null,
          clientBootId: SystemClock.bootId,
        );

        // Lượt gọi mang token của người ĐANG đăng nhập — đã đổi người thì dừng, không gửi dưới tên người sau.
        if (accountChanged()) throw const _AccountChangedException();
        final res = await _apiService.createDeclaration(request);

        final serverId = res['id'] is int ? res['id'] as int : int.tryParse(res['id']?.toString() ?? '');
        final declaredAt = res['declared_at']?.toString();
        final declaredDate = res['declared_date']?.toString();

        final syncedEntity = declaration.copyWith(
          id: serverId,
          photoTokens: tokens,
          declaredAt: declaredAt,
          declaredDate: declaredDate,
          syncStatus: 'synced',
          syncError: null,
        );

        // Đổi người ngay sau khi gửi xong: không ghi bản của người trước vào lịch sử của người sau.
        if (!accountChanged()) await saveLocalDeclaration(syncedEntity);
        // Kèm ghi nhật ký đã gửi (màn Báo cáo gửi dữ liệu) dưới tên NGƯỜI BẤM.
        await _database.markDone(outboxId, serverId: serverId);
        return syncedEntity;
      } catch (e) {
        // Đổi người trước lúc gửi ⇒ không gửi bằng token người sau, rơi xuống xếp hàng dưới tên NGƯỜI BẤM (bước 3).
        if (e is! _AccountChangedException) {
          // CÙNG luật phân loại với hàng đợi ([isPermanentRejection]): 401 / 403 `DMS_APP_FORBIDDEN` / 408 / 429 KHÔNG phải
          // bị từ chối — đánh 'error' là khai báo nằm chết, không dòng hàng đợi nào gửi lại (server khử trùng theo
          // client_uuid nên xếp hàng an toàn).
          if (isPermanentRejection(e)) {
            await updateLocalDeclarationStatus(
              declaration.clientUuid,
              syncStatus: 'error',
              error: (e as AppException).message,
            );
            await dropOutbox();
            rethrow;
          }
          debugPrint('[PositionDeclarationRepo] Lỗi tạm khi gửi -> Đưa vào hàng đợi offline: $e');
        }
      }
    }

    // 3. Chưa gửi được ⇒ dòng hàng đợi ghi sẵn sẽ gửi.
    // CỐ Ý không mang token của ảnh vừa tải lên trong lượt trực tuyến hỏng: hàng đợi tải lại MỌI `local_photo_paths`
    // (`_syncPositionDeclaration`, mỗi lần tải ra token mới) ⇒ thêm token là khai báo lên server với ảnh HAI lần. Ảnh đã
    // chép vào Documents ở bước 0 nên hàng đợi vẫn tải lại được (rà soát 24/11/2026).
    // Hàng đợi tách theo chủ ([AppDatabase.isMine]): dòng mang chủ = người bấm chỉ gửi khi CHÍNH họ đăng nhập lại, người sau
    // không thấy. Chỉ bỏ khi không biết người bấm là ai.
    if (accountChanged() && !ownerKnown) {
      await dropOutbox();
      throw const _AccountChangedException();
    }
    return declaration.copyWith(syncStatus: 'pending');
  }

  /// Ghi khai báo vào hàng đợi đồng bộ, trả id dòng.
  Future<int> _enqueueOfflineDeclaration(
    PositionDeclarationEntity declaration, {
    int? ownerUserId,
  }) async {
    final payloadMap = {
      'reason_id': declaration.reasonId,
      'outlet_id': declaration.outletId,
      'lat': declaration.lat,
      'lng': declaration.lng,
      'photo_tokens': declaration.photoTokens,
      'local_photo_paths': declaration.localPhotoPaths,
      'title': declaration.title,
      'address': declaration.address,
      'accuracy_m': declaration.accuracyM,
      'note': declaration.note,
      'is_mock_location': declaration.isMockLocation,
      'client_uuid': declaration.clientUuid,
      'client_time': declaration.clientTime,
      'reason_code': declaration.reasonCode,
      'reason_name': declaration.reasonName,
      'reason_color': declaration.reasonColor,
    };

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    return _database.enqueue(
      SyncQueueEntriesCompanion.insert(
        ownerUserId: Value.absentIfNull(ownerUserId),
        entity: 'declaration',
        op: 'create',
        clientUuid: declaration.clientUuid,
        payload: jsonEncode(payloadMap),
        createdAt: declaration.createdAtMs > 0 ? declaration.createdAtMs : nowMs,
        // Mốc LÚC BẤM — chép ảnh trước đó có thể đã mất vài giây.
        createdElapsed: SystemClock.monotonicMsAt(
            declaration.createdAtMs > 0 ? DateTime.fromMillisecondsSinceEpoch(declaration.createdAtMs) : null),
        bootId: SystemClock.bootId,
      ),
    );
  }

  @override
  Future<List<PositionDeclarationEntity>> getLocalDeclarations() async {
    final prefs = await SharedPreferences.getInstance();
    final key = declarationsListKey(prefs);
    if (key == null) return const [];
    final jsonStr = prefs.getString(key);
    if (jsonStr == null || jsonStr.isEmpty) return const [];

    try {
      final list = jsonDecode(jsonStr) as List<dynamic>;
      final declarations = list
          .whereType<Map<String, dynamic>>()
          .map((e) => PositionDeclarationEntity.fromJson(e))
          .toList();

      // Sắp xếp bản ghi mới nhất lên đầu
      declarations.sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
      return declarations;
    } catch (e) {
      debugPrint('[PositionDeclarationRepo] Lỗi đọc danh sách lịch sử: $e');
      return const [];
    }
  }

  @override
  Future<void> saveLocalDeclaration(
    PositionDeclarationEntity declaration,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final key = declarationsListKey(prefs);
    if (key == null) return;
    final currentList = await getLocalDeclarations();

    final updated = List<PositionDeclarationEntity>.from(currentList);
    final existingIdx = updated.indexWhere(
      (e) => e.clientUuid == declaration.clientUuid,
    );

    if (existingIdx >= 0) {
      updated[existingIdx] = declaration;
    } else {
      updated.insert(0, declaration);
    }

    final jsonStr = jsonEncode(updated.map((e) => e.toJson()).toList());
    await prefs.setString(key, jsonStr);
  }

  @override
  Future<void> updateLocalDeclarationStatus(
    String clientUuid, {
    required String syncStatus,
    int? serverId,
    String? declaredAt,
    String? declaredDate,
    String? error,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final key = declarationsListKey(prefs);
    if (key == null) return;
    final currentList = await getLocalDeclarations();

    final updated = List<PositionDeclarationEntity>.from(currentList);
    final existingIdx = updated.indexWhere((e) => e.clientUuid == clientUuid);

    if (existingIdx >= 0) {
      final current = updated[existingIdx];
      updated[existingIdx] = current.copyWith(
        syncStatus: syncStatus,
        id: serverId ?? current.id,
        declaredAt: declaredAt ?? current.declaredAt,
        declaredDate: declaredDate ?? current.declaredDate,
        syncError: error,
      );

      final jsonStr = jsonEncode(updated.map((e) => e.toJson()).toList());
      await prefs.setString(key, jsonStr);
    }
  }
}

/// Tài khoản đăng nhập đổi giữa lúc bấm gửi và lúc gửi / xếp hàng khai báo.
class _AccountChangedException extends AppException {
  const _AccountChangedException()
      : super('Tài khoản đăng nhập đã thay đổi trong lúc gửi khai báo. Vui lòng khai báo lại.');
}
