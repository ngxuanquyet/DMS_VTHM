import '../../domain/entities/contacts_stale_notice.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/utils/offline_photo_store.dart';
import '../../../../core/utils/string_utils.dart';
import '../../../../core/utils/system_clock.dart';
import '../../../../core/services/geo_catalog_service.dart';
import '../../domain/entities/customer_entity.dart';
import '../../domain/entities/customer_meta_entity.dart';
import '../utils/customer_payload_helper.dart';

class CustomerLocalDataSource {
  final AppDatabase _db;
  static const _uuid = Uuid();

  CustomerLocalDataSource(this._db);

  /// Tài khoản đang đăng nhập (chủ các dòng điểm bán trong máy).
  int? get ownerUserId => _db.ownerUserId;

  /// Cho repository ghi nhật ký đã gửi của lệnh gửi trực tuyến ([AppDatabase.logDirectSend]).
  AppDatabase get db => _db;

  /// Thêm mới điểm bán ngoại tuyến (§1 BB-1, BB-2, BB-3, §3.1 & §7)
  /// - Sinh client_uuid v4 ngay lúc nhập
  /// - Ghi vào SQLite (LocalCustomers)
  /// - Đẩy vào hàng đợi sync_queue (SyncQueueEntries)
  Future<CustomerEntity> createCustomerOffline(Map<String, dynamic> data) async {
    _writes++;
    // 1. Sinh client_uuid LÚC NHẬP (BB-2: một lần duy nhất, không sinh lại lúc gửi). Nơi gọi đã sinh (lần gửi trực tuyến
    // vừa hỏng mang uuid này) thì DÙNG LẠI — server chống trùng theo nó (#24698 lỗi 9).
    final givenUuid = data['client_uuid']?.toString();
    final clientUuid = (givenUuid != null && givenUuid.isNotEmpty) ? givenUuid : _uuid.v4();
    final now = DateTime.now();
    // ISO-8601 có múi giờ tường minh (§6.5)
    final clientTimeIso = '${now.toIso8601String()}+07:00';
    final nowMs = now.millisecondsSinceEpoch;

    final name = (data['name'] ?? 'Điểm bán mới').toString().trim();
    final nameUnaccent = StringUtils.toUnaccentedLower(name);
    final phone = (data['phone'] ?? '').toString().trim();
    final contactName = (data['contact_name'] ?? data['contact_person'] ?? data['contactPerson'] ?? '').toString().trim();
    final contactTitle = data['contact_title']?.toString().trim();
    final address = (data['address'] ?? '').toString().trim();
    final deliveryAddress = data['delivery_address']?.toString().trim();
    final provinceName = data['province_name']?.toString().trim();
    final wardName = data['ward_name']?.toString().trim();
    final email = data['email']?.toString().trim();
    final birthday = data['birthday']?.toString().trim();
    final type = (data['type'] ?? data['customer_type_name'] ?? data['customer_type_code'] ?? '').toString().trim();

    // KHÔNG tự điền khu vực: id 1 là một khu vực thật — mã điểm bán sinh theo nó sẽ sai vùng.
    final int? regionId =
        data['region_id'] != null ? int.tryParse(data['region_id'].toString()) : null;
    int? customerTypeId = data['customer_type_id'] != null ? int.tryParse(data['customer_type_id'].toString()) : null;
    int? channelId = data['channel_id'] != null ? int.tryParse(data['channel_id'].toString()) : null;
    int? geofenceRadiusM = data['geofence_radius_m'] != null ? int.tryParse(data['geofence_radius_m'].toString()) : null;

    // route_ids bắt buộc với nhân viên thị trường (spec 22/09/2026)
    List<int> routeIds = [];
    if (data['route_ids'] is List) {
      routeIds = (data['route_ids'] as List)
          .map((e) => int.tryParse(e.toString()))
          .whereType<int>()
          .toList();
    } else if (data['route_id'] != null) {
      final parsedRouteId = int.tryParse(data['route_id'].toString());
      if (parsedRouteId != null) routeIds.add(parsedRouteId);
    }
    // KHÔNG tự điền tuyến khi người dùng chưa chọn: id 1 là một tuyến thật trên prod — điểm bán bị gắn nhầm tuyến.

    final route = (data['route'] ?? (routeIds.isNotEmpty ? 'Tuyến ${routeIds.first}' : '')).toString().trim();

    double? lat;
    double? lng;
    if (data['coords'] is Map) {
      final cMap = data['coords'] as Map;
      lat = (cMap['lat'] as num?)?.toDouble() ?? double.tryParse(cMap['lat']?.toString() ?? '');
      lng = (cMap['lng'] as num?)?.toDouble() ?? double.tryParse(cMap['lng']?.toString() ?? '');
    } else {
      if (data['lat'] != null) {
        lat = double.tryParse(data['lat'].toString());
      }
      if (data['lng'] != null) {
        lng = double.tryParse(data['lng'].toString());
      }
    }

    // 🔴 Trích xuất toàn bộ ảnh điểm bán (token 32-hex hoặc đường dẫn tệp cục bộ)
    final List<String> extractedPhotos = [];
    void extractFrom(dynamic val) {
      if (val == null) return;
      if (val is List) {
        for (final item in val) {
          extractFrom(item);
        }
      } else if (val is String) {
        final trimmed = val.trim();
        if (trimmed.isNotEmpty && !extractedPhotos.contains(trimmed)) {
          extractedPhotos.add(trimmed);
        }
      }
    }

    extractFrom(data['photo_tokens']);
    extractFrom(data['photo_token']);
    extractFrom(data['photo_file_id']);
    extractFrom(data['photo']);
    extractFrom(data['photos']);
    extractFrom(data['local_photo_paths']);
    if (data['data'] is Map) {
      final dyn = data['data'] as Map;
      extractFrom(dyn['photo_tokens']);
      extractFrom(dyn['photo_token']);
      extractFrom(dyn['photo_file_id']);
      extractFrom(dyn['photo']);
      extractFrom(dyn['photos']);
      // 🔴 KHÔNG gom thêm ô động theo chuỗi con của mã (`anh`/`photo`/`image`): `doanh_so`, `thanh_pho`, `chi_nhanh`… từng bị
      // coi là ảnh mặt tiền ⇒ điểm bán tạo ngoại tuyến hiện ô ảnh hỏng, và ảnh của ô chụp ảnh tự khai bị gửi nhầm làm ảnh
      // mặt tiền. Ảnh ô động đi đường riêng theo giá trị ([CustomerPayloadHelper.dynamicLocalPhotoPaths]) — rà soát 05/11/2026.
    }

    final List<String> existingTokens = [];
    final List<String> localPhotoPaths = [];

    for (final pStr in extractedPhotos) {
      if (pStr.length == 32 && !pStr.contains('/') && !pStr.contains(r'\')) {
        existingTokens.add(pStr);
      } else {
        localPhotoPaths.add(pStr);
      }
    }

    // Sao chép các tệp ảnh offline vào bộ lưu trữ vĩnh viễn của app để tránh bị OS xóa cache
    final permanentPhotoPaths = await persistOfflinePhotos(localPhotoPaths, '${clientUuid}_photo');

    final List<String> allPhotos = [...existingTokens, ...permanentPhotoPaths];

    // 🔴 Sử dụng CustomerPayloadHelper đóng gói payload chuẩn theo hợp đồng 30/09/2026:
    // - Chỉ đúng 25 khoá gốc được phép
    // - Không lưu client_boot_id/queued_seconds/client_time vào payload: SyncService gắn lúc gửi từ
    //   createdAt/createdElapsed/bootId của mục hàng đợi (§9.1, nghiệp vụ 21/10/2026)
    // - Toàn bộ ô động (mw_*) gom vào 'data'
    // - lat/lng đi thành cặp
    // - route_ids là List<int>
    final payloadMap = CustomerPayloadHelper.buildCustomerApiPayload(
      sourceData: data,
      resolvedPhotoTokens: existingTokens.isNotEmpty ? existingTokens : null,
      clientUuid: clientUuid,
      isOfflineSync: true,
    );

    final dynamicData = payloadMap['data'] is Map<String, dynamic>
        ? Map<String, dynamic>.from(payloadMap['data'] as Map<String, dynamic>)
        : <String, dynamic>{};

    // Chuẩn bị payload cho hàng đợi sync_queue: lưu cả danh sách ảnh cục bộ để SyncService upload khi có mạng
    final queuePayload = Map<String, dynamic>.from(payloadMap);
    // Lần gửi trực tuyến vừa hỏng mà server CÓ THỂ đã ghi ⇒ mang dấu sang dòng hàng đợi (lần sửa sau không gộp vào nó).
    if (data[queueMaybeOnServerKey] == true) queuePayload[queueMaybeOnServerKey] = true;
    if (allPhotos.isNotEmpty) {
      queuePayload['photo_tokens'] = allPhotos;
      queuePayload['photo_token'] = allPhotos.first;
      queuePayload['photo_file_id'] = allPhotos;
      queuePayload['photo'] = allPhotos.first;
      if (permanentPhotoPaths.isNotEmpty) {
        queuePayload['local_photo_paths'] = permanentPhotoPaths;
      }
    }

    // Mã hiển thị tạm thời trên UI/SQLite trước khi server cấp mã thật
    final tempCode = 'PENDING_${clientUuid.substring(0, 6).toUpperCase()}';

    // 2–3. Ghi điểm bán + xếp hàng đợi trong CÙNG transaction — hỏng giữa chừng (app bị giết, đầy bộ nhớ) không để lại điểm
    // bán «chờ gửi» không có dòng hàng đợi (#25632).
    await _db.transaction(() async {
      await _db.insertOrUpdateCustomer(
        LocalCustomersCompanion(
          clientUuid: Value(clientUuid),
          code: Value(tempCode),
          name: Value(name),
          nameUnaccent: Value(nameUnaccent),
          regionId: Value(regionId),
          customerTypeId: Value(customerTypeId),
          channelId: Value(channelId),
          type: Value(type),
          route: Value(route),
          address: Value(address),
          provinceName: Value(provinceName),
          wardName: Value(wardName),
          contactPerson: Value(contactName),
          contactTitle: Value(contactTitle),
          phone: Value(phone),
          email: Value(email),
          lat: Value(lat),
          lng: Value(lng),
          geofenceRadiusM: Value(geofenceRadiusM),
          status: const Value('active'),
          approvalStatus: const Value('pending'), // §5.4
          syncStatus: const Value('pending'),
          // Điểm bán tạo ngoại tuyến: phiên bản 0 (#26311) — lệnh sửa xếp sau lệnh tạo gửi `contacts_base_version = 0`; máy chủ
          // tạo xong trả phiên bản thật, ghi lại lúc đồng bộ lệnh tạo.
          contactsVersion: const Value(0),
          dynamicFieldsJson: Value(jsonEncode({
            ...dynamicData,
            // Tỉnh/xã theo danh mục (#24072) — bảng không có cột riêng, giữ id ở đây để màn sửa / hiển thị offline đọc lại.
            if (payloadMap['province_id'] != null) 'province_id': payloadMap['province_id'],
            if (payloadMap['ward_id'] != null) 'ward_id': payloadMap['ward_id'],
            if (deliveryAddress != null && deliveryAddress.isNotEmpty) 'delivery_address': deliveryAddress,
            if (birthday != null && birthday.isNotEmpty) 'birthday': birthday,
            'routes': [if (route.isNotEmpty) route],
            'route_ids': routeIds,
            if (allPhotos.isNotEmpty) 'photo_tokens': allPhotos,
            if (allPhotos.isNotEmpty) 'photo_urls': allPhotos,
            if (allPhotos.isNotEmpty) 'photo_url': allPhotos.first,
            if (allPhotos.isNotEmpty) 'photo_token': allPhotos.first,
          })),
          createdAt: Value(clientTimeIso),
        ),
      );

      // 3. Đẩy vào hàng đợi sync_queue (§3.1)
      await _db.enqueue(
        SyncQueueEntriesCompanion(
          entity: const Value('customer'),
          op: const Value('create'),
          clientUuid: Value(clientUuid),
          parentUuid: const Value(null),
          payload: Value(jsonEncode(queuePayload)),
          state: const Value('pending'),
          attempts: const Value(0),
          nextAttemptAt: Value(nowMs),
          createdAt: Value(nowMs),
          createdElapsed: Value(SystemClock.nowMonotonicMs), // monotonic ms (§9.1)
          bootId: Value(SystemClock.bootId),
        ),
      );
    });

    // 4. Trả về CustomerEntity để cập nhật tức thì trên UI
    return CustomerEntity(
      id: 0, // Tạm thời 0 cho đến khi server cấp ID thật
      code: tempCode,
      name: name,
      type: type,
      route: route,
      routes: [if (route.isNotEmpty) route],
      routeIds: routeIds,
      address: address,
      contactPerson: contactName,
      contactTitle: contactTitle,
      phone: phone,
      email: email,
      lat: lat,
      lng: lng,
      status: 'active',
      approvalStatus: 'pending',
      syncStatus: 'pending',
      clientUuid: clientUuid,
      createdAt: clientTimeIso,
      dynamicFields: dynamicData,
      photoUrl: allPhotos.isNotEmpty ? allPhotos.first : null,
      photoUrls: allPhotos,
    );
  }

  /// Đọc danh sách điểm bán từ SQLite cục bộ và khử trùng lặp. Tìm kiếm làm TRONG BỘ NHỚ ở màn Khách hàng (#26289) — tầng
  /// dữ liệu không còn đường tìm theo từ khoá (#26372).
  Future<List<CustomerEntity>> getLocalCustomers() async {
    // Đang giải mã mà có lệnh sửa / tạo / xoá điểm bán chen vào ⇒ bản vừa đọc đã cũ, trả ra là đè mất phần vừa sửa trong bộ nhớ: đọc lại
    // (có trần — lượt tải đủ ghi nhiều lô thì chính nó báo màn nạp lại sau khi xong).
    for (var attempt = 0; ; attempt++) {
      final startedBefore = _writes;
      // Lệnh ghi đã XONG trong lúc đọc: nghe thẳng bảng, gồm cả nơi ghi không qua lớp này (hàng đợi đồng bộ).
      var committed = false;
      final updates = _db.tableUpdates(TableUpdateQuery.onTable(_db.localCustomers)).listen((_) => committed = true);
      final List<CustomerEntity> list;
      try {
        list = await _readLocalCustomers();
      } finally {
        unawaited(updates.cancel());
      }
      if ((startedBefore == _writes && !committed) || attempt == 2) return list;
    }
  }

  /// Số lệnh ghi bảng điểm bán đã BẮT ĐẦU qua lớp này (chưa chắc đã xong) — xem [getLocalCustomers].
  int _writes = 0;

  Future<List<CustomerEntity>> _readLocalCustomers() async {
    final rows = await _db.getAllLocalCustomers();

    // Mỗi dòng phải giải mã JSON: làm một mạch 1.000+ điểm bán là đứng hình ⇒ nhường luồng giao diện sau mỗi [_mapChunk] dòng.
    final entities = <CustomerEntity>[];
    for (var i = 0; i < rows.length; i += _mapChunk) {
      if (i > 0) await Future<void>.delayed(Duration.zero);
      entities.addAll(rows.sublist(i, math.min(i + _mapChunk, rows.length)).map(_mapRowToEntity));
    }
    return deduplicateCustomers(entities);
  }

  /// Tên «tuyến ảo» server gắn cho app đời trước (`Yii::t('dms', 'Department outlets')`, One #26015) — chỉ để dọn bản lưu cũ.
  static const String _legacyDepartmentRouteName = 'Điểm bán của phòng';

  /// MỘT điểm bán đã có id server của người đang đăng nhập — tra một dòng, không quét cả bảng như [getLocalCustomers].
  Future<CustomerEntity?> getLocalCustomerById(int id) async {
    final rows = await (_db.select(_db.localCustomers)
          ..where(_db.isMyCustomer)
          ..where((t) => t.id.equals(id))
          ..limit(1))
        .get();
    return rows.isEmpty ? null : _mapRowToEntity(rows.first);
  }

  /// Khử trùng lặp danh sách điểm bán theo ID (>0), Mã code chuẩn, và clientUuid
  static List<CustomerEntity> deduplicateCustomers(List<CustomerEntity> list) {
    final seenIds = <int>{};
    final seenCodes = <String>{};
    final seenUuids = <String>{};
    final result = <CustomerEntity>[];

    for (final c in list) {
      if (c.id > 0 && seenIds.contains(c.id)) continue;
      final cleanCode = c.code.trim();
      if (cleanCode.isNotEmpty && !cleanCode.startsWith('PENDING_') && seenCodes.contains(cleanCode)) {
        continue;
      }
      if (c.clientUuid != null && c.clientUuid!.isNotEmpty && seenUuids.contains(c.clientUuid)) {
        continue;
      }

      if (c.id > 0) seenIds.add(c.id);
      if (cleanCode.isNotEmpty && !cleanCode.startsWith('PENDING_')) seenCodes.add(cleanCode);
      if (c.clientUuid != null && c.clientUuid!.isNotEmpty) seenUuids.add(c.clientUuid!);

      result.add(c);
    }
    return result;
  }

  /// Cập nhật cache từ server về SQLite khi có mạng (không ghi đè các bản ghi đang pending và ngăn ngừa duplicate)
  /// [reconcile]: Nếu true, tự động xóa các khách hàng đã đồng bộ trên SQLite nhưng không còn tồn tại trên server
  /// [syncedIdsBeforeFetch]: ảnh chụp [syncedServerIds] lấy TRƯỚC khi gọi API — có thì reconcile CHỈ xoá điểm bán nằm
  /// trong ảnh chụp mà server không trả về. Điểm bán vừa thành "đã đồng bộ" trong lúc đang tải (hàng đợi đẩy lên,
  /// tạo khi có mạng) không có trong danh sách server vừa tải nhưng không được xoá; lần tải sau server đã trả về nó.
  ///
  /// Ghi theo LÔ [_cacheChunk] dòng, mỗi lô một giao dịch: mỗi điểm bán là 4–5 câu lệnh, để từng câu tự commit thì
  /// 2.000 điểm bán là hàng nghìn lần ghi đĩa; gộp cả 2.000 vào một giao dịch lại giữ kết nối DB duy nhất quá lâu
  /// (check-in, hàng đợi đồng bộ phải chờ). Lô chen được việc khác vào giữa.
  Future<void> cacheRemoteCustomers(
    List<CustomerEntity> remoteList, {
    bool reconcile = false,
    Set<int>? syncedIdsBeforeFetch,
    Future<bool> Function()? isStale,
    bool localEdit = false,
  }) async {
    _writes++;
    // Chủ của danh sách = người đang đăng nhập LÚC BẮT ĐẦU ghi — đổi tài khoản giữa một lô thì phần còn lại vẫn mang chủ
    // cũ (rồi bị ẩn với người mới) chứ không chảy sang người mới (#24698 nhóm 3). Chưa đăng nhập ⇒ không ghi.
    final owner = _db.ownerUserId;
    if (owner == null) return;
    for (var i = 0; i < remoteList.length; i += _cacheChunk) {
      // [isStale]: kiểm lại TRƯỚC MỖI LÔ (vd đã đổi tài khoản giữa chừng) — ghi nhiều lô nên kiểm một lần đầu là không đủ.
      if (isStale != null && await isStale()) return;
      final chunk = remoteList.sublist(i, math.min(i + _cacheChunk, remoteList.length));
      // Đọc tập "còn lệnh sửa chờ" TRONG transaction của lô: lệnh sửa xếp giữa hai lô vẫn được tính.
      await _db.transaction(() async => _cacheRemoteChunk(chunk, owner,
          unsentEdits: localEdit ? null : await _db.unsentCustomerUpdateKeys(owner), keepContactsVersion: localEdit));
    }

    if (reconcile) {
      if (isStale != null && await isStale()) return;
      final activeIds = remoteList.map((e) => e.id).where((id) => id > 0).toList();
      if (syncedIdsBeforeFetch != null) {
        await _db.deleteSyncedCustomersIn(syncedIdsBeforeFetch.difference(activeIds.toSet()), owner: owner);
      } else {
        await _db.deleteSyncedCustomersNotIn(activeIds, owner: owner);
      }
      await _db.cleanupDuplicateCustomers(owner: owner);
    }
  }

  static const _cacheChunk = 200;

  /// Số dòng xử lý liền một mạch trên luồng giao diện (giải mã khi đọc / mã hoá khi ghi) trước khi nhường.
  static const _mapChunk = 50;

  /// Ảnh chụp ID điểm bán đã đồng bộ — lấy TRƯỚC khi tải danh sách, truyền vào [cacheRemoteCustomers].
  Future<Set<int>> syncedServerIds() => _db.syncedCustomerIds();

  /// [unsentEdits]: khoá điểm bán còn lệnh SỬA chờ gửi — bản server không đè các dòng đó; null = ghi bản sửa của chính người
  /// dùng (`localEdit`), không áp luật này.
  /// [keepContactsVersion]: ghi bản sửa CỦA MÁY (`localEdit`) — không đụng `contacts_version` (bản trong bộ nhớ có thể còn phiên bản
  /// cũ hơn bản lệnh đồng bộ vừa ghi, #26311).
  Future<void> _cacheRemoteChunk(List<CustomerEntity> remoteList, int owner,
      {({Set<int> ids, Set<String> uuids})? unsentEdits, bool keepContactsVersion = false}) async {
    // Khoá các dòng đã có liên quan tới lô — đọc MỘT lần rồi tự cập nhật theo từng lệnh ghi, thay vì hỏi DB 2–3 lần mỗi điểm bán
    // (1.500 điểm bán = hàng nghìn lượt qua lại với luồng DB trong lúc đồng bộ, 28/12/2026).
    final uuids = {
      for (final r in remoteList) ...[if (r.clientUuid?.isNotEmpty ?? false) r.clientUuid!, 'server_${r.id}'],
    };
    final heldByOthers = await _db.customerUuidsHeldByOthers(owner, uuids);
    final known = await _db.customerKeysMatching(
      owner,
      ids: {for (final r in remoteList) if (r.id > 0) r.id},
      codes: {for (final r in remoteList) if (_isServerCode(r.code)) r.code},
      uuids: uuids,
    );
    for (var i = 0; i < remoteList.length; i += _mapChunk) {
      final part = remoteList.sublist(i, math.min(i + _mapChunk, remoteList.length));
      await _db.batch((batch) => _writeRemotePart(batch, part, owner, known, heldByOthers, unsentEdits, keepContactsVersion));
    }
  }

  static bool _isServerCode(String code) => code.isNotEmpty && !code.startsWith('PENDING_');

  /// Xếp lệnh ghi của [remoteList] vào [batch]; [known] (`client_uuid` → id, mã) được cập nhật theo từng lệnh để dòng sau trong lô
  /// thấy đúng như đã ghi.
  void _writeRemotePart(Batch batch, List<CustomerEntity> remoteList, int owner, Map<String, ({int? id, String code})> known,
      Set<String> heldByOthers, ({Set<int> ids, Set<String> uuids})? unsentEdits, bool keepContactsVersion) {
    for (final remote in remoteList) {
      // 1. Điểm bán này đã có trên SQLite chưa (theo serverId, code hoặc clientUuid)
      String? existingUuid;
      if (remote.id > 0) {
        existingUuid = known.entries.where((e) => e.value.id == remote.id).firstOrNull?.key;
      }
      if (existingUuid == null && _isServerCode(remote.code)) {
        existingUuid = known.entries.where((e) => e.value.code == remote.code).firstOrNull?.key;
      }
      if (existingUuid == null && known.containsKey(remote.clientUuid)) existingUuid = remote.clientUuid;

      // Dòng của chính mình còn lệnh SỬA chưa gửi ⇒ KHÔNG đè bằng bản server (cũ hơn phần sửa): đè thì phần sửa ngoại tuyến
      // "biến mất" trên máy — kể cả toạ độ dùng tính khoảng cách check-in (#24698 vòng 3). Gửi xong thì lần tải sau cập nhật.
      if (unsentEdits != null &&
          existingUuid != null &&
          (unsentEdits.ids.contains(known[existingUuid]!.id) || unsentEdits.uuids.contains(existingUuid))) {
        continue;
      }

      // Giữ nguyên clientUuid của bản ghi hiện có để UPDATE thay vì INSERT thêm bản ghi mới. Trùng khoá dòng chờ gửi của
      // tài khoản khác ⇒ bỏ qua, không ghi đè.
      final clientUuid = existingUuid ?? remote.clientUuid ?? 'server_${remote.id}';
      if (heldByOthers.contains(clientUuid)) continue;
      final nameUnaccent = StringUtils.toUnaccentedLower(remote.name);

      _db.batchInsertOrUpdateCustomer(
        batch,
        LocalCustomersCompanion(
          id: Value(remote.id),
          clientUuid: Value(clientUuid),
          ownerUserId: Value(owner),
          code: Value(remote.code),
          name: Value(remote.name),
          nameUnaccent: Value(nameUnaccent),
          type: Value(remote.type),
          customerTypeId: Value(remote.customerTypeId),
          channelName: Value(remote.channelName),
          channelId: Value(remote.channelId),
          regionId: Value(remote.regionId),
          route: Value(remote.route),
          address: Value(remote.address),
          provinceName: Value(remote.provinceName),
          wardName: Value(remote.wardName),
          contactPerson: Value(remote.contactPerson),
          contactTitle: Value(remote.contactTitle),
          phone: Value(remote.phone),
          email: Value(remote.email),
          lat: Value(remote.lat),
          lng: Value(remote.lng),
          geofenceRadiusM: Value(remote.geofenceRadiusM),
          status: Value(remote.status),
          approvalStatus: Value(remote.approvalStatus),
          syncStatus: const Value('synced'),
          // Cùng bản server với nhóm liên hệ trong `dynamicFieldsJson` (#26311) — dòng còn lệnh sửa chờ đã bỏ qua ở trên.
          contactsVersion: keepContactsVersion ? const Value.absent() : Value(remote.contactsVersion),
          dynamicFieldsJson: Value(jsonEncode({
            ...remote.dynamicFields,
            if (remote.erpChannels.isNotEmpty)
              'erp_channels': remote.erpChannels.map((c) => c.toJson()).toList(),
            if (remote.territories.isNotEmpty) 'territories': remote.territories,
            'erp_linked': remote.erpLinked,
            if (remote.territoryCode != null) 'territory_code': remote.territoryCode,
            if (remote.ownChannelIds.isNotEmpty) 'own_channel_ids': remote.ownChannelIds,
            if (remote.createdByName != null) 'created_by_name': remote.createdByName,
            if (remote.updatedByName != null) 'updated_by_name': remote.updatedByName,
            if (remote.regionName != null) 'region_name': remote.regionName,
            if (remote.routes.isNotEmpty) 'routes': remote.routes,
            if (remote.routeIds.isNotEmpty) 'route_ids': remote.routeIds,
            if (remote.inCareArea) 'in_care_area': true,
            if (remote.inDepartment) 'in_department': true,
            if (remote.photoUrl != null) 'photo_url': remote.photoUrl,
            if (remote.photoUrls.isNotEmpty) 'photo_urls': remote.photoUrls,
            if (remote.approvalLabel != null) 'approval_label': remote.approvalLabel,
            if (remote.approvalColor != null) 'approval_color': remote.approvalColor,
            if (remote.approvalNote != null) 'approval_note': remote.approvalNote,
            if (remote.approvalAt != null) 'approval_at': remote.approvalAt,
          })),
          createdAt: Value(remote.createdAt),
          updatedAt: Value(remote.updatedAt),
        ),
      );

      // Nếu có bản ghi trùng thừa khác có cùng server ID nhưng clientUuid khác -> dọn dẹp
      known[clientUuid] = (id: remote.id, code: remote.code);
      if (remote.id > 0 && known.entries.any((e) => e.value.id == remote.id && e.key != clientUuid)) {
        batch.deleteWhere(_db.localCustomers,
            (tbl) => tbl.ownerUserId.equals(owner) & tbl.id.equals(remote.id) & tbl.clientUuid.isNotValue(clientUuid));
        known.removeWhere((uuid, k) => k.id == remote.id && uuid != clientUuid);
      }
    }
  }

  /// Xóa điểm bán khỏi SQLite cục bộ
  Future<void> deleteCustomerLocal(int id) async {
    _writes++;
    await _db.deleteCustomerById(id);
  }

  /// Xóa bản ghi điểm bán chờ đồng bộ khỏi SQLite và hủy hàng đợi sync
  /// `false` = điểm bán có thể đã lên server, không xoá ([AppDatabase.deletePendingCustomer]).
  Future<bool> deletePendingCustomer(String clientUuid) async {
    _writes++;
    return _db.deletePendingCustomer(clientUuid);
  }

  /// Chép ảnh điểm bán chờ gửi vào `offline_customer_photos` ([OfflinePhotoStore.persist]); [prefix] theo client_uuid.
  Future<List<String>> persistOfflinePhotos(List<String> paths, String prefix) =>
      OfflinePhotoStore.persist(paths, dirName: 'offline_customer_photos', prefix: prefix, throwOnError: true);

  /// Cập nhật thông tin điểm bán offline/lỗi và làm mới hàng đợi đồng bộ
  Future<CustomerEntity> updateCustomerOffline(
    String clientUuid,
    Map<String, dynamic> changesIn,
  ) async {
    _writes++;
    var changes = changesIn;
    final existingRows = await (_db.select(_db.localCustomers)
          ..where((tbl) => tbl.clientUuid.equals(clientUuid)))
        .get();

    if (existingRows.isEmpty) {
      throw Exception('Không tìm thấy bản ghi điểm bán offline với UUID: $clientUuid');
    }

    final existing = existingRows.first;
    // Ảnh mới của lần sửa ngoại tuyến (đường dẫn trên máy) ⇒ chép vào thư mục lưu lâu dài TRƯỚC khi xếp hàng (#24698).
    if (changes['photo_tokens'] is List) {
      changes = {
        ...changes,
        'photo_tokens': await persistOfflinePhotos(
            (changes['photo_tokens'] as List).map((e) => e.toString()).toList(), '${clientUuid}_edit'),
      };
    }
    Map<String, dynamic> dynFields = {};
    try {
      if (existing.dynamicFieldsJson.isNotEmpty) {
        dynFields = jsonDecode(existing.dynamicFieldsJson) as Map<String, dynamic>;
      }
    } catch (_) {}
    // Lệnh SỬA riêng (dòng tạo đang / đã gửi) mang bản gốc nhóm người liên hệ (#26311) — lấy TRƯỚC khi áp lần sửa vào bản máy.
    // Gộp thẳng vào dòng TẠO thì dùng `changes` gốc (form tạo của máy chủ không nhận bản gốc).
    final suaRieng = withContactsBase(changes, existing.contactsVersion, dynFields[kContactsGroupCode]);

    // 1. Phân giải các trường cập nhật
    final name = changes['name']?.toString() ?? existing.name;
    final nameUnaccent = StringUtils.toUnaccentedLower(name);
    final code = changes['code']?.toString() ?? existing.code;
    final customerTypeId = changes.containsKey('customer_type_id')
        ? (changes['customer_type_id'] as int?)
        : existing.customerTypeId;
    final channelId = changes.containsKey('channel_id')
        ? (changes['channel_id'] as int?)
        : existing.channelId;
    final regionId = changes.containsKey('region_id')
        ? (changes['region_id'] as int?)
        : existing.regionId;
    // Tỉnh/xã theo danh mục (#24072): lần sửa đụng cặp id ⇒ tên hiển thị lấy theo id mới (danh mục đã nạp), không giữ chữ cũ;
    // đổi tỉnh mà không gửi xã ⇒ bỏ xã (như server).
    final suaGeo = changes.containsKey('province_id') || changes.containsKey('ward_id');
    final geoCatalog = GeoCatalogService.memory;
    final pidMoi = int.tryParse(changes['province_id']?.toString() ?? '');
    final widMoi = changes.containsKey('ward_id') ? int.tryParse(changes['ward_id']?.toString() ?? '') : null;
    final provinceName = suaGeo
        ? (changes.containsKey('province_id') ? (pidMoi == null ? null : geoCatalog?.province(pidMoi)?.fullName) : existing.provinceName)
        : (changes.containsKey('province_name') ? changes['province_name']?.toString() : existing.provinceName);
    final wardName = suaGeo
        ? (widMoi == null ? null : geoCatalog?.ward(widMoi)?.fullName)
        : (changes.containsKey('ward_name') ? changes['ward_name']?.toString() : existing.wardName);
    // Ô XOÁ TRẮNG đến đây là khoá có mặt với giá trị null (màn sửa gửi `null`) ⇒ xét `containsKey`, không `?? cũ`: lấy giá
    // trị cũ thì bản trong máy và dòng tạo chờ gửi vẫn mang SĐT / người liên hệ đã xoá (rà soát 24/11/2026).
    final contactPerson = changes.containsKey('contact_name')
        ? (changes['contact_name']?.toString() ?? '')
        : (changes.containsKey('contact_person')
            ? (changes['contact_person']?.toString() ?? '')
            : existing.contactPerson);
    final contactTitle = changes.containsKey('contact_title')
        ? changes['contact_title']?.toString()
        : existing.contactTitle;
    final phone = changes.containsKey('phone') ? (changes['phone']?.toString() ?? '') : existing.phone;
    final email = changes.containsKey('email')
        ? changes['email']?.toString()
        : existing.email;
    final address = changes.containsKey('address') ? (changes['address']?.toString() ?? '') : existing.address;
    final lat = changes.containsKey('coords')
        ? (changes['coords'] is Map ? (changes['coords']['lat'] as num?)?.toDouble() : null)
        : (changes.containsKey('lat')
            ? (changes['lat'] is num ? (changes['lat'] as num).toDouble() : null)
            : existing.lat);
    final lng = changes.containsKey('coords')
        ? (changes['coords'] is Map ? (changes['coords']['lng'] as num?)?.toDouble() : null)
        : (changes.containsKey('lng')
            ? (changes['lng'] is num ? (changes['lng'] as num).toDouble() : null)
            : existing.lng);
    final route = changes.containsKey('route')
        ? (changes['route']?.toString() ?? existing.route)
        : existing.route;

    if (changes.containsKey('routes') && changes['routes'] is List) {
      dynFields['routes'] = (changes['routes'] as List).map((e) => e.toString()).toList();
    } else if (changes.containsKey('route')) {
      dynFields['routes'] = [route];
    }
    if (changes.containsKey('route_ids') && changes['route_ids'] is List) {
      dynFields['route_ids'] = (changes['route_ids'] as List)
          .map((e) => int.tryParse(e.toString()))
          .whereType<int>()
          .toList();
    }

    if (changes['data'] is Map<String, dynamic>) {
      dynFields.addAll(changes['data'] as Map<String, dynamic>);
    }
    // Tỉnh/xã theo danh mục (#24072) — giữ id trong dynFields (bảng SQLite không có cột riêng).
    for (final k in const ['province_id', 'ward_id']) {
      if (changes.containsKey(k)) dynFields[k] = int.tryParse(changes[k]?.toString() ?? '');
    }
    if (changes.containsKey('province_id') && !changes.containsKey('ward_id')) dynFields['ward_id'] = null;

    // Sinh nhật (ô gốc) lưu kèm dynamicFields như tỉnh/xã để màn sửa nạp lại đúng giá trị vừa sửa (#24698 lỗi 11).
    if (changes['birthday'] != null) dynFields['birthday'] = changes['birthday'];
    if (changes.containsKey('delivery_address')) dynFields['delivery_address'] = changes['delivery_address'];

    if (changes['photo_tokens'] is List) {
      final photos = (changes['photo_tokens'] as List).map((e) => e.toString()).toList();
      dynFields['photo_tokens'] = photos;
      dynFields['photo_urls'] = photos;
      if (photos.isNotEmpty) {
        dynFields['photo_url'] = photos.first;
      }
    } else if (changes['photos'] is List) {
      final photos = (changes['photos'] as List).map((e) => e.toString()).toList();
      dynFields['photo_tokens'] = photos;
      dynFields['photo_urls'] = photos;
      if (photos.isNotEmpty) {
        dynFields['photo_url'] = photos.first;
      }
    }

    final nowIso = DateTime.now().toIso8601String();

    // 2. Ghi đè vào SQLite LocalCustomers: chuyển syncStatus về 'pending', approvalStatus về 'pending'
    await (_db.update(_db.localCustomers)..where((tbl) => tbl.clientUuid.equals(clientUuid))).write(
      LocalCustomersCompanion(
        name: Value(name),
        nameUnaccent: Value(nameUnaccent),
        code: Value(code),
        customerTypeId: Value(customerTypeId),
        channelId: Value(channelId),
        regionId: Value(regionId),
        route: Value(route),
        provinceName: Value(provinceName),
        wardName: Value(wardName),
        contactPerson: Value(contactPerson),
        contactTitle: Value(contactTitle),
        phone: Value(phone),
        email: Value(email),
        address: Value(address),
        lat: Value(lat),
        lng: Value(lng),
        dynamicFieldsJson: Value(jsonEncode(dynFields)),
        syncStatus: const Value('pending'),
        approvalStatus: const Value('pending'),
        updatedAt: Value(nowIso),
      ),
    );

    // 3. Cập nhật payload trong hàng đợi sync_queue và hồi phục trạng thái từ dead/error về pending
    final queueEntries = await (_db.select(_db.syncQueueEntries)
          ..where((tbl) =>
              _db.isMine(tbl) &
              tbl.clientUuid.equals(clientUuid) &
              tbl.entity.equals('customer') &
              tbl.op.equals('create'))
          ..orderBy([(tbl) => OrderingTerm.asc(tbl.id)]))
        .get();

    final nowMs = DateTime.now().millisecondsSinceEpoch;

    final createEntry = queueEntries.firstOrNull;
    // Dòng tạo còn chờ nhưng CÓ THỂ đã tới server (đã gửi mà hỏng giữa chừng, hoặc lần tạo trực tuyến quá giờ): gửi lại
    // cùng client_uuid thì server trả bản cũ, phần gộp mất im lặng (rà soát #24698 vòng 3). Dòng 'dead' = server đã từ
    // chối ⇒ chưa có trên server, vẫn gộp để sửa lỗi rồi gửi lại.
    if (createEntry != null &&
        (createEntry.state == 'sending' ||
            createEntry.state == 'done' ||
            (createEntry.state == 'pending' && queueMaybeOnServer(createEntry.payload)))) {
      // Dòng tạo ĐANG gửi / ĐÃ gửi: gộp vào nó là mất phần sửa — đang gửi thì lúc xong `markDone` đè trạng thái, đã gửi
      // thì gửi lại cùng client_uuid server trả bản cũ. Xếp một lệnh SỬA riêng, chạy sau dòng tạo (lấy mã server của nó).
      await enqueueCustomerUpdate(
        serverId: createEntry.serverId ?? 0,
        clientUuid: clientUuid,
        changes: suaRieng,
        nowMs: nowMs,
      );
    } else if (createEntry != null) {
      final entry = createEntry;
      Map<String, dynamic> queuePayload = {};
      try {
        queuePayload = jsonDecode(entry.payload) as Map<String, dynamic>;
      } catch (_) {}
      // Dòng 'dead' = server đã TỪ CHỐI ⇒ chắc chắn chưa có trên server: bỏ dấu "có thể đã tới", không thì lần sửa kế tiếp
      // (dòng đã về 'pending') thành lệnh SỬA riêng chờ một dòng tạo vẫn mang lỗi cũ.
      if (entry.state == 'dead') queuePayload.remove(queueMaybeOnServerKey);

      // Trộn các thay đổi mới vào queuePayload
      queuePayload['name'] = name;
      queuePayload['code'] = code;
      if (customerTypeId != null) queuePayload['customer_type_id'] = customerTypeId;
      // #23682: KHÔNG gửi `channel_id` (kênh MobiWork cũ) — server bỏ qua từ 19/10/2026 và sẽ gỡ ở bước 2.
      if (regionId != null) queuePayload['region_id'] = regionId;
      if (provinceName != null) queuePayload['province_name'] = provinceName;
      if (wardName != null) queuePayload['ward_name'] = wardName;
      // Có id tỉnh/xã ⇒ gửi id, bỏ chữ (server từ chối gửi cả hai).
      for (final k in const ['province_id', 'ward_id']) {
        if (changes.containsKey(k)) queuePayload[k] = dynFields[k];
      }
      // Lần sửa có đụng cặp id (kể cả XOÁ = null) ⇒ bỏ chữ cũ: để lại thì lúc đồng bộ bộ dựng payload thấy id null, gửi chữ,
      // server dịch lại đúng tỉnh vừa xoá (review 23/10).
      if (changes.containsKey('province_id') || changes.containsKey('ward_id') ||
          queuePayload['province_id'] != null || queuePayload['ward_id'] != null) {
        queuePayload.remove('province_name');
        queuePayload.remove('ward_name');
      }
      // Ô trống / xoá trắng ⇒ GỠ khoá khỏi dòng tạo (server tạo với ô trống); chỉ «bỏ qua» thì giá trị cũ của lần tạo vẫn
      // nằm trong payload và được gửi đi dù người dùng đã xoá (rà soát 24/11/2026).
      void ganHoacGo(String k, String? v) => (v == null || v.isEmpty) ? queuePayload.remove(k) : queuePayload[k] = v;
      ganHoacGo('contact_name', contactPerson);
      queuePayload..remove('contact_person')..remove('contactPerson');
      ganHoacGo('contact_title', contactTitle);
      ganHoacGo('phone', phone);
      ganHoacGo('email', email);
      // Sinh nhật là ô GỐC (không phải ô động trong `data`) — #24698 lỗi 11.
      if (changes['birthday'] != null) queuePayload['birthday'] = changes['birthday'];
      if (changes.containsKey('delivery_address')) queuePayload['delivery_address'] = changes['delivery_address'];
      ganHoacGo('address', address);
      // Màn sửa gửi toạ độ dạng `coords` ({lat, lng, accuracy, mock}) và bộ dựng payload ƯU TIÊN `coords` hơn lat/lng ⇒
      // phải thay chính `coords`; chỉ ghi lat/lng thì lúc đồng bộ vẫn gửi toạ độ cũ của lần tạo (#24698 lỗi 10).
      if (changes.containsKey('coords')) {
        queuePayload['coords'] = changes['coords'];
        queuePayload.remove('lat');
        queuePayload.remove('lng');
      } else {
        if (lat != null) queuePayload['lat'] = lat;
        if (lng != null) queuePayload['lng'] = lng;
        if (changes.containsKey('lat') || changes.containsKey('lng')) queuePayload.remove('coords');
      }
      if (changes['data'] is Map) {
        final existingData = queuePayload['data'] is Map ? (queuePayload['data'] as Map) : {};
        queuePayload['data'] = {...existingData, ...(changes['data'] as Map)};
      }
      final newPhotos = changes['photo_tokens'] is List
          ? changes['photo_tokens']
          : (changes['photos'] is List ? changes['photos'] : null);
      if (newPhotos != null) {
        // Màn sửa gửi TRỌN danh sách ảnh hiện có ⇒ nó là nguồn duy nhất. Bỏ các khoá ảnh cũ (SyncService gom ảnh từ tất
        // cả): để lại đường dẫn ảnh đã mất trong `local_photo_paths` thì dòng tạo bị từ chối lại mãi dù người dùng đã sửa.
        for (final k in const ['local_photo_paths', 'localPhotoPaths', 'photo', 'photos', 'photo_token', 'photo_file_id']) {
          queuePayload.remove(k);
        }
        queuePayload['photo_tokens'] = newPhotos;
      }
      if (changes.containsKey('route')) queuePayload['route'] = route;
      if (changes.containsKey('routes')) queuePayload['routes'] = changes['routes'];
      if (changes.containsKey('route_ids')) queuePayload['route_ids'] = changes['route_ids'];

      // Ghi CÓ ĐIỀU KIỆN trạng thái vừa đọc: lô đồng bộ có thể vừa giành dòng ('sending') giữa lúc đọc và lúc ghi — ghi
      // đè thì trạng thái quay về 'pending' rồi lô gửi xong markDone, phần gộp mất (rà soát #24698 lỗi 8). Không ghi được
      // ⇒ xếp lệnh SỬA riêng như ca dòng tạo đang gửi.
      final written = await (_db.update(_db.syncQueueEntries)
            ..where((tbl) => tbl.id.equals(entry.id) & tbl.state.equals(entry.state)))
          .write(
        SyncQueueEntriesCompanion(
          payload: Value(jsonEncode(queuePayload)),
          state: const Value('pending'),
          attempts: const Value(0),
          nextAttemptAt: Value(nowMs),
          lastError: const Value(null),
        ),
      );
      if (written == 0) {
        await enqueueCustomerUpdate(serverId: entry.serverId ?? 0, clientUuid: clientUuid, changes: suaRieng, nowMs: nowMs);
        return _mapRowToEntity((await (_db.select(_db.localCustomers)
                  ..where((tbl) => tbl.clientUuid.equals(clientUuid)))
                .get())
            .first);
      }

      // Lệnh SỬA xếp từ lần sửa trước (lúc dòng tạo đang gửi) chạy SAU dòng tạo — không phủ phần sửa mới này lên nó thì
      // nó đè giá trị CŨ lên điểm bán vừa tạo bằng giá trị mới.
      final pendingUpdate = await _db.latestUnsentCustomerUpdate(0, clientUuid);
      if (pendingUpdate != null) {
        await enqueueCustomerUpdate(
          serverId: pendingUpdate.serverId ?? 0,
          clientUuid: clientUuid,
          changes: suaRieng,
          nowMs: nowMs,
        );
      }
    } else if ((existing.id ?? 0) > 0) {
      // Điểm bán ĐÃ lên server mà dòng tạo đã được dọn (quá hạn giữ): tạo lại dòng TẠO cùng client_uuid thì server trả
      // bản cũ, phần sửa mất ⇒ xếp lệnh SỬA theo mã server.
      await enqueueCustomerUpdate(serverId: existing.id!, clientUuid: clientUuid, changes: suaRieng, nowMs: nowMs);
    } else {
      // Nếu chưa có trong sync_queue, tạo mục mới
      final queuePayload = {
        'name': name,
        'code': code,
        'customer_type_id': customerTypeId,
        // #23682: không gửi `channel_id` (kênh MobiWork cũ) — server bỏ qua, sẽ gỡ ở bước 2.
        'region_id': regionId,
        // Có id tỉnh/xã (#24072) ⇒ gửi id, bỏ chữ (server từ chối gửi cả hai).
        if (dynFields.containsKey('province_id') || dynFields.containsKey('ward_id')) ...{
          'province_id': dynFields['province_id'],
          'ward_id': dynFields['ward_id'],
        } else ...{
          'province_name': provinceName,
          'ward_name': wardName,
        },
        'contact_name': contactPerson,
        'contact_title': contactTitle,
        'phone': phone,
        'email': email,
        'address': address,
        'lat': lat,
        'lng': lng,
        'route': route,
        'routes': changes['routes'] is List ? changes['routes'] : [route],
        if (changes.containsKey('route_ids')) 'route_ids': changes['route_ids'],
        'data': dynFields,
      };

      await _db.enqueue(
        SyncQueueEntriesCompanion(
          entity: const Value('customer'),
          op: const Value('create'),
          clientUuid: Value(clientUuid),
          payload: Value(jsonEncode(queuePayload)),
          state: const Value('pending'),
          attempts: const Value(0),
          nextAttemptAt: Value(nowMs),
          createdAt: Value(nowMs),
          createdElapsed: Value(SystemClock.nowMonotonicMs),
          bootId: Value(SystemClock.bootId),
        ),
      );
    }

    // 4. Lấy bản ghi vừa cập nhật và trả về CustomerEntity
    final updatedRows = await (_db.select(_db.localCustomers)
          ..where((tbl) => tbl.clientUuid.equals(clientUuid)))
        .get();

    return _mapRowToEntity(updatedRows.first);
  }

  /// Xóa sạch các khách hàng đã đồng bộ khỏi SQLite (dùng khi cần dọn cache cũ nhiễm tên tỉnh/mock data)
  Future<void> clearSyncedCustomers() async {
    await _db.deleteSyncedCustomersNotIn(const []);
  }

  CustomerEntity _mapRowToEntity(LocalCustomer row) {
    Map<String, dynamic> dynFields = {};
    try {
      if (row.dynamicFieldsJson.isNotEmpty) {
        dynFields = jsonDecode(row.dynamicFieldsJson) as Map<String, dynamic>;
      }
    } catch (_) {}

    String? localPhotoUrl;
    List<String> localPhotoUrls = [];
    if (dynFields['photo_urls'] is List) {
      localPhotoUrls = (dynFields['photo_urls'] as List)
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    } else if (dynFields['photo_tokens'] is List) {
      localPhotoUrls = (dynFields['photo_tokens'] as List)
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    if (localPhotoUrls.isNotEmpty) {
      localPhotoUrl = localPhotoUrls.first;
    } else if (dynFields['photo_url'] != null && dynFields['photo_url'].toString().trim().isNotEmpty) {
      localPhotoUrl = dynFields['photo_url'].toString().trim();
      localPhotoUrls = [localPhotoUrl];
    } else if (dynFields['photo_token'] != null && dynFields['photo_token'].toString().trim().isNotEmpty) {
      localPhotoUrl = dynFields['photo_token'].toString().trim();
      localPhotoUrls = [localPhotoUrl];
    }

    List<String> localRoutes = [];
    if (dynFields['routes'] is List) {
      localRoutes = (dynFields['routes'] as List)
          .map((e) => e?.toString().trim() ?? '')
          .where((e) => !CustomerEntity.isInvalidOrProvinceRoute(e, provinceName: row.provinceName))
          .toList();
    }
    if (localRoutes.isEmpty && !CustomerEntity.isInvalidOrProvinceRoute(row.route, provinceName: row.provinceName)) {
      localRoutes = [row.route.trim()];
    }

    var resolvedRowRoute = localRoutes.isNotEmpty
        ? localRoutes.first
        : (CustomerEntity.isInvalidOrProvinceRoute(row.route, provinceName: row.provinceName)
            ? 'Chưa phân tuyến'
            : row.route.trim());

    List<int> localRouteIds = [];
    if (dynFields['route_ids'] is List) {
      localRouteIds = (dynFields['route_ids'] as List)
          .map((e) => int.tryParse(e.toString()))
          .whereType<int>()
          .toList();
    }
    // Bản lưu của app đời trước còn mang «tuyến ảo» id âm (One #26015) và chưa có cờ `in_department` ⇒ suy cờ từ đó, bỏ id âm
    // và tên của nó — mở app lần đầu sau khi lên bản khi mất sóng vẫn thấy điểm bán của phòng, tới lần tải danh sách sau.
    final legacyDepartment = localRouteIds.any((id) => id < 0);
    if (legacyDepartment) {
      localRouteIds = localRouteIds.where((id) => id >= 0).toList();
      localRoutes = localRoutes.where((r) => r != _legacyDepartmentRouteName).toList();
      if (resolvedRowRoute == _legacyDepartmentRouteName) {
        resolvedRowRoute = localRoutes.isNotEmpty ? localRoutes.first : 'Chưa phân tuyến';
      }
    }

    // Kênh ERP & Tuyến Bravo theo Spec 20/10/2026
    List<ErpChannelEntity> localErpChannels = [];
    if (dynFields['erp_channels'] is List) {
      for (final item in dynFields['erp_channels'] as List) {
        if (item is Map<String, dynamic>) {
          localErpChannels.add(ErpChannelEntity.fromJson(item));
        } else if (item is Map) {
          localErpChannels.add(ErpChannelEntity.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }

    List<String> localTerritories = [];
    if (dynFields['territories'] is List) {
      localTerritories = (dynFields['territories'] as List)
          .map((e) => e?.toString().trim() ?? '')
          .where((e) => e.isNotEmpty)
          .toList();
    }

    final bool localErpLinked = dynFields['erp_linked'] == true;
    // "_ALL" = Toàn kênh (không gắn tuyến) — server lưu trống, bản lưu máy cũng vậy.
    final rawTerritory = dynFields['territory_code']?.toString();
    final String? localTerritoryCode = rawTerritory == kTerritoryAll ? null : rawTerritory;

    List<int> localOwnChannelIds = [];
    if (dynFields['own_channel_ids'] is List) {
      localOwnChannelIds = (dynFields['own_channel_ids'] as List)
          .map((e) => int.tryParse(e.toString()))
          .whereType<int>()
          .toList();
    }

    Color accent = const Color(0xFF10B981);
    if (row.type.contains('NPP') || row.type.contains('Cấp 1')) {
      accent = const Color(0xFF3B82F6);
    } else if (row.type.contains('Siêu thị')) {
      accent = const Color(0xFF8B5CF6);
    }

    return CustomerEntity(
      id: row.id ?? 0,
      code: row.code,
      name: row.name,
      customerTypeId: row.customerTypeId,
      type: row.type.isNotEmpty ? row.type : 'Đại lý',
      channelId: row.channelId,
      channelName: row.channelName,
      regionId: row.regionId,
      regionName: dynFields['region_name']?.toString() ??
          dynFields['region']?.toString() ??
          (dynFields['data'] is Map ? dynFields['data']['region_name']?.toString() : null),
      route: resolvedRowRoute,
      routes: localRoutes,
      routeIds: localRouteIds,
      inCareArea: dynFields['in_care_area'] == true,
      inDepartment: dynFields['in_department'] == true || legacyDepartment,
      erpChannels: localErpChannels,
      territories: localTerritories,
      erpLinked: localErpLinked,
      territoryCode: localTerritoryCode,
      ownChannelIds: localOwnChannelIds,
      address: row.address,
      provinceName: row.provinceName,
      wardName: row.wardName,
      contactPerson: row.contactPerson,
      contactTitle: row.contactTitle,
      phone: row.phone,
      email: row.email,
      lat: row.lat,
      lng: row.lng,
      geofenceRadiusM: row.geofenceRadiusM,
      status: row.status,
      approvalStatus: row.approvalStatus,
      approvalLabel: dynFields['approval_label']?.toString(),
      approvalColor: dynFields['approval_color']?.toString(),
      approvalNote: dynFields['approval_note']?.toString(),
      approvalAt: dynFields['approval_at']?.toString(),
      syncStatus: row.syncStatus,
      clientUuid: row.clientUuid,
      contactsVersion: row.contactsVersion,
      isToday: CustomerEntity.isSameDayOfWeek(
            CustomerEntity.extractDayOfWeekFromName(resolvedRowRoute),
            DateTime.now().weekday,
          ) ||
          localRoutes.any(
            (r) => CustomerEntity.isSameDayOfWeek(
              CustomerEntity.extractDayOfWeekFromName(r),
              DateTime.now().weekday,
            ),
          ),
      createdByName: dynFields['created_by_name']?.toString() ??
          dynFields['created_by_code']?.toString() ??
          dynFields['created_by']?.toString() ??
          dynFields['creator_name']?.toString() ??
          (dynFields['data'] is Map ? (dynFields['data']['created_by_name'] ?? dynFields['data']['created_by'])?.toString() : null),
      updatedByName: dynFields['updated_by_name']?.toString() ??
          dynFields['updated_by_code']?.toString() ??
          dynFields['updated_by']?.toString() ??
          dynFields['updater_name']?.toString() ??
          (dynFields['data'] is Map ? (dynFields['data']['updated_by_name'] ?? dynFields['data']['updated_by'])?.toString() : null),
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
      accentColor: accent,
      dynamicFields: dynFields,
      photoUrl: localPhotoUrl,
      photoUrls: localPhotoUrls,
    );
  }

  /// Còn lệnh SỬA điểm bán [serverId] / [clientUuid] chưa gửi xong (chờ / đang gửi) của người đang đăng nhập không.
  Future<bool> hasUnsentCustomerUpdate(int serverId, String? clientUuid) async =>
      await _db.latestUnsentCustomerUpdate(serverId, clientUuid) != null;

  /// Đẩy yêu cầu cập nhật thông tin điểm bán vào hàng đợi sync_queue (op: update)
  Future<void> enqueueCustomerUpdate({
    required int serverId,
    required String clientUuid,
    required Map<String, dynamic> changes,
    required int nowMs,
  }) async {
    // Ảnh mới của lần sửa (điểm bán đã lên server, sửa lúc mất mạng) ⇒ chép vào thư mục lưu lâu dài (#24698).
    if (changes['photo_tokens'] is List) {
      changes = {
        ...changes,
        'photo_tokens': await persistOfflinePhotos(
            (changes['photo_tokens'] as List).map((e) => e.toString()).toList(), '${clientUuid}_edit'),
      };
    }
    // Kiểm tra xem đã có mục update pending cho khách hàng này trong queue chưa — CỦA CHÍNH người đang đăng nhập (#24400):
    // gộp vào dòng của người khác là gửi bản sửa của mình dưới tên họ.
    // serverId 0 = "chưa có mã" (lệnh sửa xếp lúc dòng tạo đang gửi) — KHÔNG khớp theo nó, kẻo gộp phần sửa điểm bán B vào
    // lệnh sửa của điểm bán A.
    final latest = await _db.latestUnsentCustomerUpdate(serverId, clientUuid);

    // CHỈ gộp vào lệnh sửa MỚI NHẤT chưa xong, và chỉ khi nó còn chờ: dòng ĐANG gửi mà gộp thêm thì lúc gửi xong
    // `markDone` đè — phần gộp mất; gộp vào dòng cũ hơn một dòng khác thì dòng sau gửi sau, đè phần vừa sửa (vòng 3).
    // Lệnh có ô ma trận SOS KHÔNG gộp (#24698 vòng 8): server lấy giờ bấm của dòng làm mốc đo ô ma trận — dòng gộp chỉ có MỘT
    // mốc, sai với một trong hai lần sửa (phiếu khảo sát nộp giữa hai lần thì hoặc bị số cũ đè, hoặc đè mất số mới). Xoá trắng
    // ô (null) có thể là ô ma trận ⇒ cũng không gộp.
    bool coMaTran(Map<String, dynamic> p) => p['data'] is Map &&
        (p['data'] as Map).values.any((v) => v == null || (v is Map && v.containsKey('counts')));
    Map<String, dynamic> oldPayload = {};
    if (latest != null) {
      try {
        oldPayload = jsonDecode(latest.payload) as Map<String, dynamic>;
      } catch (_) {}
    }
    if (latest != null && latest.state == 'pending' && !coMaTran(oldPayload) && !coMaTran(changes)) {
      final entry = latest;
      final merged = {...oldPayload, ...changes};
      // Bản gốc nhóm người liên hệ (#26311) giữ của lệnh CŨ NHẤT — máy chủ đối chiếu với trạng thái lúc tải TRƯỚC cả hai lần sửa;
      // lấy bản gốc của lần sau (= máy sau lần sửa trước, chưa lên máy chủ) thì lần sửa trước bị coi là «máy chủ đã có» ⇒ mất.
      if (oldPayload.containsKey('contacts_base_version')) {
        merged['contacts_base_version'] = oldPayload['contacts_base_version'];
        merged['contacts_base_rows'] = oldPayload['contacts_base_rows'];
      } else if (oldPayload['data'] is Map && (oldPayload['data'] as Map).containsKey(kContactsGroupCode)) {
        // Lệnh cũ (xếp từ bản app chưa biết phiên bản) đã sửa nhóm mà KHÔNG có bản gốc ⇒ lệnh gộp cũng không mang bản gốc: máy chủ
        // «chỉ thêm + rà» (spec §8.3). Mượn bản gốc của lần sửa sau (= máy SAU lần sửa cũ) thì lần sửa cũ bị coi là đã có ⇒ mất im lặng.
        merged.remove('contacts_base_version');
        merged.remove('contacts_base_rows');
      }
      // `data` (ô động) chỉ mang các ô ĐÃ ĐỔI của từng lần sửa ⇒ gộp theo ô, không để lần sau đè mất ô của lần trước.
      if (oldPayload['data'] is Map && changes['data'] is Map) {
        merged['data'] = {...oldPayload['data'] as Map, ...changes['data'] as Map};
      }
      // `erp_link_changes` (#24331) là DANH SÁCH đề xuất — gộp theo mã khách (lần sửa sau thắng), không để lần sau đè mất lần trước.
      if (oldPayload['erp_link_changes'] is List && changes['erp_link_changes'] is List) {
        final theoMa = <String, dynamic>{};
        for (final e in [...oldPayload['erp_link_changes'] as List, ...changes['erp_link_changes'] as List]) {
          // `code` = mã ERP, chỉ còn ở lệnh xếp từ bản ≤ 21; đọc mỗi khoá đó thì mọi mục mã khách One bị rơi lúc gộp (#27304).
          final ma = e is Map ? e['sales_customer_code'] ?? e['code'] : null;
          if (ma != null) theoMa[ma.toString()] = e;
        }
        merged['erp_link_changes'] = theoMa.values.toList();
      }
      // Ghi CÓ ĐIỀU KIỆN còn 'pending': lô vừa giành dòng giữa lúc đọc và lúc ghi thì KHÔNG ghi đè (phần gộp sẽ mất khi
      // lô markDone) — xếp dòng mới bên dưới (rà soát #24698 lỗi 8).
      final written = await (_db.update(_db.syncQueueEntries)
            ..where((tbl) => tbl.id.equals(entry.id) & tbl.state.equals('pending')))
          .write(
        SyncQueueEntriesCompanion(
          payload: Value(jsonEncode(merged)),
          state: const Value('pending'),
          attempts: const Value(0),
          nextAttemptAt: Value(nowMs),
          lastError: const Value(null),
        ),
      );
      if (written > 0) return;
    }
    await _db.enqueue(
      SyncQueueEntriesCompanion(
        entity: const Value('customer'),
        op: const Value('update'),
        clientUuid: Value(clientUuid),
        serverId: Value(serverId),
        payload: Value(jsonEncode(changes)),
        state: const Value('pending'),
        attempts: const Value(0),
        nextAttemptAt: Value(nowMs),
        createdAt: Value(nowMs),
        createdElapsed: Value(SystemClock.nowMonotonicMs),
        bootId: Value(SystemClock.bootId),
      ),
    );
  }
}
