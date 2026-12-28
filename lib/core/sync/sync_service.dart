import '../../features/customer/domain/entities/contacts_stale_notice.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../database/app_database.dart';
import '../database/database_provider.dart';
import '../errors/app_exceptions.dart';
export '../errors/app_exceptions.dart' show openVisitErrorCode;
import '../network/api_client.dart';
import '../network/connectivity_provider.dart';
import '../network/refresh_outcome.dart';
import '../services/app_notification_service.dart';
import '../utils/image_upload_helper.dart';
import '../utils/offline_photo_store.dart';
import '../utils/system_clock.dart';
import 'queue_failure_chain.dart';
import 'sync_entity_group.dart';
import '../../features/notifications/presentation/viewmodels/notifications_view_model.dart';
import '../../features/customer/presentation/viewmodels/customer_view_model.dart';
import '../../features/customer/data/utils/customer_payload_helper.dart';
import '../../features/position_declaration/data/repositories/position_declaration_repository_impl.dart';
import '../../features/route/presentation/viewmodels/route_view_model.dart';
import '../../features/travel/presentation/viewmodels/travel_view_model.dart';
import '../../features/visit/data/repositories/visit_repository_impl.dart';
import '../../features/visit/domain/entities/visit_entity.dart';
import '../../features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_constants.dart';
import '../dynamic_form/matrix_photo_key.dart';
import '../network/outlet_contract.dart';

final syncServiceProvider = Provider<SyncService>((ref) {
  final db = ref.read(appDatabaseProvider);
  final apiClient = ref.read(apiClientProvider);
  final service = SyncService(db, apiClient, ref);
  ref.onDispose(() {
    service.dispose();
  });
  return service;
});

/// Mục bị chặn vì phiên đăng nhập (401 / thu quyền app) chờ bao lâu mới thử lại — đăng nhập lại thì "Đồng bộ ngay"
/// hoặc lượt đổi mạng gửi ngay, không phải chờ hết khoảng này.
const Duration authBlockedRetryDelay = Duration(minutes: 1);

/// Mục con chờ lượt / điểm bán cha có mã server: lùi NGẮN cố định, không tính attempts (không phải lần gửi hỏng) — đến hạn mọi
/// nhịp là vòng nóng, lùi kiểu lỗi (tới 300 giây) thì cha xong rồi con vẫn nằm chờ (#25195).
const Duration parentPendingRetryDelay = Duration(seconds: 30);

/// Trần số lần check-in bị server trả [openVisitErrorCode] (mỗi lần cách tối đa 5 phút ⇒ ≈ 2 giờ CÓ MẠNG). Trần kỹ thuật
/// chống vòng lặp vĩnh viễn (mục chờ gửi chặn đăng xuất): lượt trước không được đóng trong chừng ấy thì báo lỗi ở "Lỗi
/// đồng bộ" thay vì thử mãi. Màn tuyến đưa lượt treo lên để nhân viên check-out / huỷ trước khi tới trần. Đếm RIÊNG
/// trong payload ([openVisitCountKey]) — không dùng `attempts`: "Đồng bộ ngay" đặt lại `attempts`, và `attempts` còn
/// đếm cả lỗi mạng/5xx.
const int openVisitMaxAttempts = 24;

/// Khoá nội bộ trong payload dòng tạo lượt: số lần server trả [openVisitErrorCode]. KHÔNG gửi lên server.
const String openVisitCountKey = '_still_open_count';

/// Trần cho lỗi LẶP LẠI TẤT ĐỊNH mà hàng đợi coi là tạm (#25874): trang không phải API (WAF 403 / 413 / mạng Wi-Fi đòi
/// đăng nhập trả 200 HTML). Không có trần thì
/// mục thử lại mãi: người dùng tưởng đã lưu, mục con chờ mãi, đăng xuất bị chặn. Cần CẢ HAI điều kiện (đủ số lần VÀ chuỗi
/// kéo dài) — "Đồng bộ ngay" / kéo làm mới bỏ qua lịch thử lại, chỉ đếm lần thì vài phút sự cố là chết oan. Hàng đợi chỉ
/// chạy khi có mạng nên mỗi lần đếm là một lần THẬT SỰ gửi được tới đâu đó. Tới trần ⇒ dead kèm câu rõ, hiện ở "Lỗi đồng
/// bộ" có nút "Gửi lại" — CHỈ áp cho loại gửi lại được (AppDatabase.canRetryKind) mà KHÔNG phải dòng tạo cha (điểm bán,
/// check-in, chấm công — thử lại mãi, xem _handleErrorByStatus). Luật chống kẹt của hàng đợi trên máy, không phải nghiệp vụ.
const int stuckMaxFailures = 30;
const Duration stuckGiveUpAfter = Duration(hours: 6);

/// Khoá trong payload — tiền tố `_server_failure` để "Gửi lại" (AppDatabase.requeueDead) xoá sạch, và để
/// [withoutQueueChainKeys] gỡ trước khi gửi.
const String stuckFailuresKey = '_server_failure_stuck_count';
const String stuckFirstMsKey = '_server_failure_stuck_first_ms';
const String stuckLastMsKey = '_server_failure_stuck_last_ms';

/// Hai lần lỗi cách nhau quá khoảng này thì chuỗi đứt, đếm lại từ đầu — vài lần lỗi lẻ tẻ trong nhiều ngày (sóng yếu, app
/// tắt giữa chừng) không phải "lỗi lặp lại tất định". Lớn hơn trần lịch thử lại (5 phút) nhiều lần.
const Duration stuckChainGap = Duration(minutes: 30);

/// Ghi một lần lỗi lặp lại tất định vào [payload]. Trả payload mới và đã tới trần chưa ([stuckMaxFailures] lần VÀ kéo
/// dài ≥ [stuckGiveUpAfter], không đứt quá [stuckChainGap]). Payload hỏng ⇒ giữ nguyên, không tới trần.
(String, bool) recordStuckFailure(String payload, {required int nowMs}) {
  Map<String, dynamic> p;
  try {
    final d = jsonDecode(payload);
    if (d is! Map) return (payload, false);
    p = Map<String, dynamic>.from(d);
  } catch (_) {
    return (payload, false);
  }
  final last = p[stuckLastMsKey] is num ? (p[stuckLastMsKey] as num).toInt() : null;
  final broken = last == null || nowMs - last > stuckChainGap.inMilliseconds;
  final count = (broken || p[stuckFailuresKey] is! num ? 0 : (p[stuckFailuresKey] as num).toInt()) + 1;
  final first = !broken && p[stuckFirstMsKey] is num ? (p[stuckFirstMsKey] as num).toInt() : nowMs;
  p[stuckFailuresKey] = count;
  p[stuckFirstMsKey] = first;
  p[stuckLastMsKey] = nowMs;
  return (jsonEncode(p), count >= stuckMaxFailures && nowMs - first >= stuckGiveUpAfter.inMilliseconds);
}

/// Bản sao [payload] bỏ các khoá đếm lỗi nội bộ (`_server_failure*`). Loại mang các khoá này: loại đếm trần
/// (AppDatabase.canRetryKind trừ dòng tạo cha — phiếu, ảnh viếng thăm, ảnh chấm công) và loại chặn check-out
/// (AppDatabase.checkoutGatedEntities); nơi gửi NGUYÊN payload của chúng phải gỡ (hiện chỉ phiếu).
Map<String, dynamic> withoutQueueChainKeys(Map<String, dynamic> payload) =>
    Map<String, dynamic>.from(payload)..removeWhere((k, _) => k.startsWith('_server_failure'));

/// Dòng TẠO mà mục con cần mã server của nó (lượt viếng thăm, điểm bán, lượt chấm công).
bool _isParentCreate(SyncQueueEntry e) =>
    e.op == 'create' && const {'visit', 'customer', 'attendance_punch'}.contains(e.entity);

/// Mã gắn cho phản hồi 2xx của dòng tạo mà KHÔNG có mã bản ghi (trang đăng nhập của Wi-Fi công cộng trả 200 HTML…).
AppException _missingServerIdError(String what) => AppException(
    'Máy chủ trả phản hồi không đúng khi gửi $what (không có mã bản ghi) — mạng có thể đang chặn hoặc đòi đăng nhập Wi-Fi. '
    'Sẽ tự gửi lại.',
    null,
    nonApiResponseCode);

class SyncDeadError {
  final int entryId;
  final String entity;
  final String clientUuid;
  final int? statusCode;
  final String message;

  const SyncDeadError({
    required this.entryId,
    required this.entity,
    required this.clientUuid,
    this.statusCode,
    required this.message,
  });

  @override
  String toString() => 'SyncDeadError(id: $entryId, entity: $entity, code: $statusCode, msg: $message)';
}

class SyncResult {
  final int totalEntries;
  final int successCount;
  final List<SyncDeadError> deadErrors;
  final int retryableCount;

  const SyncResult({
    this.totalEntries = 0,
    this.successCount = 0,
    this.deadErrors = const [],
    this.retryableCount = 0,
  });

  bool get hasDeadErrors => deadErrors.isNotEmpty;
  bool get hasErrors => deadErrors.isNotEmpty || retryableCount > 0;
  bool get isSuccess => totalEntries > 0 && deadErrors.isEmpty && retryableCount == 0;
}

/// [authBlocked]: máy chủ không nhận phiên đăng nhập (401 / chưa được cấp quyền app DMS) — lỗi của PHIÊN, không phải
/// của mục: mục giữ nguyên chờ gửi và cả lô dừng (các mục sau cũng sẽ nhận đúng lỗi đó).
/// [waitingParent]: mục con chờ cha có mã server — không phải một lần gửi, KHÔNG ăn suất [batchLimit] của lượt.
/// Câu từ chối của lệnh huỷ lượt ([SyncService._cancelRefusalOf]).
enum _CancelRefusal { checkedOut, alreadyCancelled }

enum _SyncItemStatus { success, dead, retryable, authBlocked, skipped, waitingParent }

/// Mục con chưa gửi được vì lượt cha chưa có serverId — chờ cha, KHÔNG tính là một lần gửi hỏng (không đếm vào chuỗi lỗi
/// thả check-out, [SyncService.releasesCheckout]).
class _ParentPendingException extends AppException {
  const _ParentPendingException(super.message);
}

/// Khoá nội bộ trong payload dòng TẠO điểm bán: `{đường dẫn ảnh trong máy: {token, at}}` — token đã tải ở lượt thử trước
/// (#26462). Không bao giờ gửi lên máy chủ (CustomerPayloadHelper chỉ lấy khoá trong danh sách trắng; còn gỡ thẳng).
const String customerUploadedTokensKey = '_uploaded_photo_tokens';

/// Token ảnh khai báo vị trí đã tải lên: `{đường dẫn: {token, at}}` — lần thử sau dùng lại, chỉ trong [customerUploadedTokenReuseWindow] (máy chủ
/// dọn ảnh không gắn khai báo sau 1 ngày; token đã bị dọn thì khai báo bị từ chối vì thiếu ảnh).
const String declarationUploadedTokensKey = '_uploaded_declaration_tokens';

/// Token ảnh tạm của máy chủ bị dọn sau khoảng một ngày ⇒ chỉ dùng lại token tải trong vòng này; cũ hơn thì tải lại từ tệp
/// gốc (không gửi token có thể đã chết ⇒ 422 dòng tạo).
const Duration customerUploadedTokenReuseWindow = Duration(hours: 12);

/// Bảng token đã tải trong [payload] (bản chép, sửa được).
Map<String, dynamic> customerUploadedTokensOf(Map<String, dynamic> payload) {
  final raw = payload[customerUploadedTokensKey];
  return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
}

/// Token đã tải cho ảnh [path] nếu còn trong cửa dùng lại ([customerUploadedTokenReuseWindow]); ngược lại `null`.
String? reusableUploadedToken(Map<String, dynamic> uploaded, String path, int nowMs) {
  final hit = uploaded[path];
  if (hit is! Map) return null;
  final token = hit['token']?.toString();
  final at = hit['at'] is num ? (hit['at'] as num).toInt() : null;
  if (token == null || token.length != 32 || at == null) return null;
  final age = nowMs - at;
  return age >= 0 && age < customerUploadedTokenReuseWindow.inMilliseconds ? token : null;
}

/// Phiếu trong hàng đợi còn ảnh CẦN TẢI: một ô ảnh có trong [photoKeys] (khoá `_local_photo_paths`, kể cả khoá ma trận
/// `<ô>::<loại>`) đang giữ chuỗi chưa là token. Chỉ xét ô ảnh — ô chọn nhiều cũng là danh sách chuỗi (rà soát 24/11/2026).
bool formAnswersNeedPhotoUpload(Map<String, dynamic> answers, Iterable<String> photoKeys) {
  for (final key in photoKeys) {
    if (!hasPhotoSlot(answers, key)) continue;
    final m = splitMatrixPhotoKey(key);
    final dynamic value = m == null ? answers[key] : ((answers[m.$1] as Map)['photos'] as Map)[m.$2];
    final items = value is List ? value.map((e) => e.toString()) : (value is String ? [value] : const <String>[]);
    if (items.any((s) => s.trim().isNotEmpty && !isUploadedPhotoToken(s.trim()))) return true;
  }
  return false;
}

/// Mã ô điểm bán mà màn điền khoá theo điểm bán của lượt (cùng danh sách `_isCustomerBlock` của MarketFormRenderer, trừ vế
/// kiểu `ref_customer` — payload hàng đợi không mang kiểu ô; phiếu xếp hàng từ bản này mang thêm `_outlet_codes`).
const Set<String> _outletAnswerCodes = {'customer_id', 'khach_hang_id', 'diem_ban_khao_sat'};

/// Đổi id điểm bán TRONG MÁY [localId] sang [serverId] ở các ô điểm bán của [answers] (giá trị số / chuỗi số, hoặc danh
/// sách). Chỉ ô có mã điểm bán ([_outletAnswerCodes]) hoặc nằm trong [outletCodes] (ô `ref_customer` mã khác — phiếu ghi
/// lúc xếp hàng, `_outlet_codes`, #25875) — ô số có giá trị trùng [localId] (vd 0) không được đổi.
Map<String, dynamic> replaceOfflineOutletInAnswers(Map<String, dynamic> answers, int localId, int serverId,
    {Iterable<String> outletCodes = const []}) {
  bool same(dynamic v) => (v is num || v is String) && int.tryParse(v.toString().trim()) == localId;
  final extra = outletCodes.map((c) => c.toLowerCase()).toSet();
  final out = Map<String, dynamic>.from(answers);
  for (final key in answers.keys) {
    if (!_outletAnswerCodes.contains(key.toLowerCase()) && !extra.contains(key.toLowerCase())) continue;
    final v = answers[key];
    if (same(v)) {
      out[key] = serverId;
    } else if (v is List && v.any(same)) {
      out[key] = [for (final x in v) same(x) ? serverId : x];
    }
  }
  return out;
}

/// Tiến trình đồng bộ ngoại tuyến (§3, §4, §8 SPEC-DONG-BO-OFFLINE-2026-09-15.md)
class SyncService {
  final AppDatabase _db;
  final ApiClient _apiClient;
  final Ref _ref;

  bool _isSyncing = false;

  /// Dòng hàng đợi đang được màn gửi TRỰC TUYẾN (ảnh viếng thăm ghi hàng đợi trước khi tải — app bị tắt giữa chừng thì
  /// lần mở sau gửi tiếp). Lô đồng bộ bỏ qua các dòng này để không tải cùng ảnh song song; chỉ sống trong RAM — app chết
  /// là dòng tự về tay hàng đợi. Tĩnh: nơi giữ không cần dựng SyncService.
  static final Set<int> _heldForOnline = {};

  static void holdForOnline(int id) => _heldForOnline.add(id);

  static void releaseOnline(int id) => _heldForOnline.remove(id);

  static bool isHeldForOnline(int id) => _heldForOnline.contains(id);

  /// Mục vừa bị chặn vì phiên là do bị thu quyền app (DMS_APP_FORBIDDEN), không phải 401.
  bool _lastAuthBlockForbidden = false;

  /// Phiên đã bị xoá khỏi máy (AuthInterceptor xoá khi máy chủ từ chối làm mới) — không còn refresh token.
  static Future<bool> sessionCleared() async {
    try {
      final token = (await SharedPreferences.getInstance()).getString(AppConstants.keyRefreshToken);
      return token == null || token.isEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Hoàn tất khi lượt gửi ĐANG chạy xong (null khi rảnh) — để nơi gọi CHỜ thay vì nhận kết quả rỗng của lời gọi trùng.
  Completer<void>? _runDone;

  bool get isSyncing => _isSyncing;

  /// Mục con chưa lấy được serverId của mục cha. Mặc định là lỗi tạm (thử lại sau). Chỉ ném 4xx (đi đường dead chuẩn
  /// — người dùng thấy ở "Lỗi đồng bộ", xoá được) khi KHÔNG BAO GIỜ có serverId nữa — kẻo thử lại mãi và chặn đăng
  /// xuất vĩnh viễn (đăng xuất chờ hết mục chờ gửi):
  /// - cha không còn trong máy (dọn mục lỗi / huỷ lượt; dòng done chỉ bị dọn sau AppDatabase.doneRetention và khi không
  ///   còn mục con chưa xong);
  /// - cha bị từ chối (dead) mà KHÔNG phải điểm bán — chỉ điểm bán được sửa rồi gửi lại (hồi dead → pending ở
  ///   customer_local_data_source), nên con của điểm bán bị từ chối vẫn phải chờ;
  /// - cha đã `done` mà KHÔNG có serverId (bản app cũ đánh dấu xong khi gặp 409 / phản hồi 200 không phải API) — không
  ///   bao giờ có mã nữa (#24401). Bản này không còn đánh dấu xong dòng tạo thiếu mã.
  /// Không ghi parentUuid (ảnh chấm công chờ "lượt chấm gần nhất", dòng cũ) KHÔNG tính là hết hy vọng (thử lại).
  Never _throwParentUnresolved(SyncQueueEntry entry, SyncQueueEntry? parent, String message, {String? parentUuid}) {
    final effectiveParentUuid = parentUuid ?? entry.parentUuid;
    final hopeless = effectiveParentUuid != null &&
        (parent == null ||
            (parent.state == 'dead' && parent.entity != 'customer') ||
            // Điểm bán: lần tải danh sách sau gắn được id theo client_uuid (nhánh tra điểm bán trong máy) ⇒ còn chờ được.
            (parent.state == 'done' && (parent.serverId ?? 0) <= 0 && parent.entity != 'customer'));
    if (hopeless) throw AppException('$message — mục cha không còn hoặc không thể đồng bộ', 410);
    throw _ParentPendingException(message);
  }
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  Timer? _pollingTimer;
  Timer? _onlineSyncTimer;
  final Random _random = Random();
  final List<SyncDeadError> _recentDeadErrors = [];

  List<SyncDeadError> get recentDeadErrors => List.unmodifiable(_recentDeadErrors);

  void clearRecentDeadErrors() {
    _recentDeadErrors.clear();
  }

  SyncService(this._db, this._apiClient, this._ref) {
    _init();
  }

  Future<void> _init() async {
    // 1. Hồi phục các mục 'sending' mồ côi về 'pending' khi khởi động (§3.3 Luật 5)
    // TUYỆT ĐỐI không hồi phục các mục 'dead' (lỗi 4xx)
    try {
      final recovered = await _db.recoverOrphanedSendingEntries();
      if (recovered > 0) {
        debugPrint('[SyncService] Đã hồi phục $recovered mục kẹt ở state "sending" về "pending"');
      }
    } catch (e) {
      debugPrint('[SyncService] Lỗi khi hồi phục sending entries: $e');
    }
    // Mục hàng đợi của tính năng đã gỡ (thao tác vật tư của bản cũ) — mọi trạng thái, kể cả dead ở "Lỗi đồng bộ".
    try {
      await _db.purgeRetiredQueueEntries();
    } catch (e) {
      debugPrint('[SyncService] Lỗi khi dọn mục hàng đợi của tính năng đã gỡ: $e');
    }

    // 2. Lắng nghe thay đổi kết nối mạng (§3.3)
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((results) {
      final hasConnection = results.any((r) => r != ConnectivityResult.none);
      if (hasConnection) {
        debugPrint('[SyncService] Phát hiện có mạng -> Tự động kích hoạt syncQueue()');
        syncQueue();
      }
    });

    // 2b. Cờ mạng của app lật về CÓ MẠNG (sau khi dò thật — lắng nghe hệ điều hành ở trên chạy TRƯỚC lúc cờ lật nên lượt đó
    // dừng vì "không có mạng") ⇒ gửi ngay, không chờ nhịp 60s (#24698 vòng 4).
    // Hoãn vài giây: nơi vừa thấy có mạng thường tự gọi gửi ngay (lượt chạy song song thì lời gọi đó bị bỏ qua, nơi gọi đọc
    // kết quả rỗng) — lượt tự động chạy SAU, gặp lượt đang chạy thì tự bỏ qua.
    try {
      _ref.listen<bool>(connectivityProvider.select((s) => s.isOnline), (prev, next) {
        if (prev != false || !next) return;
        _onlineSyncTimer?.cancel();
        _onlineSyncTimer = Timer(const Duration(seconds: 3), syncQueue);
      });
    } catch (e) {
      // Provider đã bị huỷ trong lúc _init còn chờ (đăng xuất / test kết thúc) — không còn gì để nghe.
      debugPrint('[SyncService] Không nghe được cờ mạng: $e');
    }

    // 3. Chu kỳ kiểm tra định kỳ (polling nhẹ mỗi 60s cho các mục đến hạn retry)
    _pollingTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      syncQueue();
    });

    // 4. Cảnh báo tồn đọng hàng đợi ngoại tuyến khi khởi động
    try {
      final pendingEntries = await _db.getPendingQueueEntries(limit: 50);
      final grouped = SyncEntityGroupHelper.groupEntries(pendingEntries);
      if (grouped.length >= 3) {
        final summary = SyncEntityGroupHelper.buildSummaryText(pendingEntries);
        _ref.read(appNotificationServiceProvider).notifyOfflineQueuePending(
              pendingCount: grouped.length,
              summaryText: summary,
            );
        _ref.invalidate(unreadNotificationCountProvider);
      }
    } catch (_) {}
  }

  void dispose() {
    _connectivitySubscription?.cancel();
    _pollingTimer?.cancel();
    _onlineSyncTimer?.cancel();
  }

  /// Kích hoạt xử lý hàng đợi đồng bộ.
  /// Tuân thủ Bất biến §3.3 Luật 4: Duy nhất MỘT tiến trình gửi chạy tại một thời điểm.
  /// Nếu [force] = true: cưỡng chế reset trạng thái stuck, bỏ qua kiểm tra nextAttemptAt (người dùng bấm đồng bộ).
  ///
  /// Đang có lượt chạy: lời gọi thường bị bỏ qua; lời gọi [force] (người dùng bấm «Gửi dữ liệu ngay») được GỘP vào MỘT lượt
  /// force chạy ngay sau lượt hiện tại ([_forceAfterCurrent] — mọi lời gọi trong lúc chờ dùng chung kết quả của nó). Bỏ qua
  /// thì lần bấm bị nuốt, mục xếp sau lúc lượt kia nạp lô nằm chờ tới nhịp 60s; mỗi lần bấm một lượt thì bấm ba lần là ba
  /// lượt nối nhau (#25195). Vẫn chỉ MỘT lượt tại một thời điểm: chờ lặp vì lúc thức dậy lượt khác có thể vừa chen vào.
  ///
  /// Không tính vào kết quả "kéo xuống làm mới" ([RefreshOutcome.untracked]): đẩy hàng đợi không phải tải dữ liệu mới.
  Future<SyncResult> syncQueue({bool force = false}) {
    if (!force || !_isSyncing) return RefreshOutcome.untracked(() => _syncQueue(force: force));
    return _forceAfterCurrent ??= RefreshOutcome.untracked(() async {
      while (_isSyncing) {
        await waitUntilIdle();
      }
      // Gỡ TRƯỚC khi chạy (cùng đoạn đồng bộ): lần bấm trong lúc lượt force này chạy (nó đã nạp lô) xếp một lượt mới sau nó.
      _forceAfterCurrent = null;
      return _syncQueue(force: true);
    });
  }

  /// Lượt force đang chờ lượt hiện tại xong — xem [syncQueue].
  Future<SyncResult>? _forceAfterCurrent;

  /// Chờ lượt gửi đang chạy (nếu có) xong.
  Future<void> waitUntilIdle() async {
    while (_runDone != null) {
      await _runDone!.future;
    }
  }

  /// Đẩy CHỈ các mục con chặn check-out (ảnh / phiếu) của lượt [visitClientUuid] lên server TRƯỚC check-out trực
  /// tuyến: server đếm ảnh/phiếu ở cổng check-out (#24698 vòng 2). Không reset lịch thử lại / không xử lý phần còn lại
  /// của hàng đợi. Lượt gửi đang chạy thì CHỜ nó xong. Có trần [timeout] để nút check-out không quay mãi. Trả `false`
  /// nếu vẫn còn mục chưa gửi được.
  Future<bool> flushVisitCheckoutChildren(
    String visitClientUuid, {
    Duration timeout = visitChildFlushTimeout,
  }) async {
    try {
      return await _flushVisitCheckoutChildren(visitClientUuid).timeout(timeout);
    } on TimeoutException {
      debugPrint('[SyncService] Hết ${timeout.inSeconds}s chờ đẩy ảnh/phiếu của lượt $visitClientUuid.');
      return false;
    }
  }

  Future<bool> _flushVisitCheckoutChildren(String visitClientUuid) async {
    await waitUntilIdle();
    if (!await hasBlockingCheckoutChildren(visitClientUuid)) return true;
    await RefreshOutcome.untracked(() => _syncQueue(force: false, onlyCheckoutChildrenOf: visitClientUuid));
    await waitUntilIdle();
    return !await hasBlockingCheckoutChildren(visitClientUuid);
  }

  /// Còn mục con chưa gửi mà VẪN giữ check-out (cùng luật hàng đợi: mục đã hỏng quá trần thì thôi giữ — [releasesCheckout]).
  Future<bool> hasBlockingCheckoutChildren(String visitClientUuid) async =>
      (await _db.getOpenCheckoutChildren(visitClientUuid)).any((c) => !releasesCheckout(c));

  /// Đẩy lệnh của các lượt viếng thăm còn chờ (check-in / check-out / huỷ + ảnh / phiếu của chúng) TRƯỚC
  /// check-in trực tuyến lượt mới (#24698 vòng 2). Cùng cách [flushVisitCheckoutChildren]. Trả `false` nếu còn lệnh lượt
  /// chưa lên server ⇒ check-in mới phải đi hàng đợi (đứng sau lượt trước — [AppDatabase.isVisitCreateHeld]).
  Future<bool> flushVisitLifecycle({Duration timeout = visitChildFlushTimeout}) async {
    // Đường nhanh: không còn lệnh lượt nào ⇒ check-in KHÔNG phải chờ lượt đồng bộ đang chạy (ảnh, điểm bán…).
    if (!await _db.hasOpenVisitLifecycleEntries()) return true;
    try {
      return await _flushVisitLifecycle().timeout(timeout);
    } on TimeoutException {
      debugPrint('[SyncService] Hết ${timeout.inSeconds}s chờ đẩy lệnh lượt viếng thăm còn chờ.');
      return false;
    }
  }

  Future<bool> _flushVisitLifecycle() async {
    await waitUntilIdle();
    if (!await _db.hasOpenVisitLifecycleEntries()) return true;
    await RefreshOutcome.untracked(() => _syncQueue(force: false, onlyVisitLifecycle: true));
    await waitUntilIdle();
    return !await _db.hasOpenVisitLifecycleEntries();
  }

  Future<SyncResult> _syncQueue({
    required bool force,
    String? onlyCheckoutChildrenOf,
    bool onlyVisitLifecycle = false,
  }) async {
    if (_isSyncing) {
      debugPrint('[SyncService] syncQueue đang chạy, bỏ qua lời gọi trùng lặp.');
      return const SyncResult();
    }
    _isSyncing = true;
    final runDone = Completer<void>();
    _runDone = runDone;

    int successCount = 0;
    int retryableCount = 0;
    // Lô thành công chỉ gồm mục chấm công ⇒ không tải lại điểm bán/tuyến ở `finally` (xem chỗ gán).
    bool onlyAttendance = false;
    final List<SyncDeadError> currentDeadErrors = [];

    try {
      if (force) {
        // Hồi phục sending mồ côi và reset hoãn retry của pending. TUYỆT ĐỐI không đụng đến dead (4xx vĩnh viễn)
        await _db.recoverOrphanedSendingEntries(resetPendingBackoff: true);
      }

      // Neo lại đồng hồ máy trước khi tính `queued_seconds`: máy có thể đã ngủ từ lần neo trước.
      await SystemClock.refresh();

      // Kiểm tra kết nối mạng
      final isOnline = _ref.read(connectivityProvider).isOnline;
      if (!isOnline && !force) {
        debugPrint('[SyncService] Không có kết nối mạng, tạm dừng đồng bộ.');
        return const SyncResult();
      }

      // Lấy danh sách pending theo FIFO, tối đa 50 mục (§3.3 Luật 6)
      // Không bao giờ lấy các mục 'dead' (lỗi 4xx vĩnh viễn không retry)
      // Chế độ đẩy mục con chặn check-out của MỘT lượt (trước check-out trực tuyến): chỉ mục pending của lượt đó, bỏ qua
      // lịch thử lại của riêng chúng (người dùng đang chờ ở nút check-out), không đụng mục khác.
      final entries = onlyCheckoutChildrenOf != null
          ? await _db.getPendingCheckoutChildren(onlyCheckoutChildrenOf)
          : onlyVisitLifecycle
              ? await _db.getPendingVisitLifecycleEntries()
          : await _db.getPendingQueueEntries(limit: 50, force: force);
      if (entries.isEmpty) {
        // Hàng đợi rỗng ⇒ KHÔNG tải lại gì: lượt định kỳ 60s / đổi mạng / màn gọi đồng bộ mà ép tải lại toàn bộ điểm
        // bán (1.000+ điểm ≈ 11 lượt API + ghi SQLite + các màn nạp lại) mỗi phút là nguồn giật + tốn dữ liệu. Danh sách
        // vẫn được làm mới: tải ngầm khi mở/chuyển màn (sau 5 phút), kéo làm mới, và sau khi đẩy được mục (dưới).
        debugPrint('[SyncService] Không có mục nào cần gửi trong hàng đợi.');
        return const SyncResult();
      }

      debugPrint('[SyncService] Bắt đầu đồng bộ ${entries.length} mục trong hàng đợi (force: $force)...');

      final List<SyncQueueEntry> succeededEntries = [];
      var sessionRejected = false;
      var forbidden = false;
      var totalEntries = 0;
      var page = entries;
      // Số mục ĐÃ thử gửi (không tính mục bị hoãn) — trần 50 mỗi lượt (§3.3 Luật 6). Mục hoãn (check-out chờ ảnh, check-in
      // chờ lượt trước) luôn tới hạn: chỉ đọc 50 dòng đầu thì chúng lấp kín lô và mục phía sau (vd Chấm ra cuối ngày) không
      // bao giờ được gửi (rà soát #24698 vòng 3) ⇒ trang đầy mà chưa tiêu hết trần thì đọc tiếp trang kế.
      var attempted = 0;
      const batchLimit = 50;
      // Trần số trang đọc mỗi lượt: mỗi mục hoãn tốn vài truy vấn — quét cả hàng đợi dài mỗi phút là giật máy.
      var pagesLeft = 10;
      final paged = onlyCheckoutChildrenOf == null && !onlyVisitLifecycle;

      pages:
      while (true) {
        totalEntries += page.length;
        for (final entry in page) {
          // Kiểm tra lại kết nối trước mỗi mục (trừ khi force)
          if (!_ref.read(connectivityProvider).isOnline && !force) {
            debugPrint('[SyncService] Mất mạng giữa chừng, dừng lô đồng bộ.');
            break pages;
          }

          // Lô nạp sẵn trong RAM: đã đổi người đăng nhập giữa chừng (đăng xuất → người khác vào) thì KHÔNG gửi tiếp mục
          // của người trước bằng token người sau (#24400) — để nguyên, chờ đúng chủ.
          if (entry.ownerUserId != _db.ownerUserId) {
            debugPrint('[SyncService] Đã đổi người đăng nhập, dừng lô đồng bộ.');
            break pages;
          }

          if (paged && attempted >= batchLimit) break pages;

          // Check-out nhường ảnh / phiếu chưa gửi của cùng lượt — để nguyên pending, vòng sau xét lại.
          if (await _db.isCheckoutHeld(entry, released: releasesCheckout)) {
            debugPrint('[SyncService] Hoãn check-out #${entry.id}: còn ảnh/phiếu của lượt chưa gửi.');
            // Tính là "chưa xong" — kết quả/thông báo đồng bộ không được báo thành công khi lượt còn chưa check-out.
            retryableCount++;
            continue;
          }

          // Check-in lượt sau / khai báo vị trí nhường check-out còn chờ của lượt trước (server không mở lượt mới khi lượt cũ còn mở).
          if (await _db.isVisitCreateHeld(entry)) {
            debugPrint('[SyncService] Hoãn ${entry.entity} #${entry.id}: check-out của lượt trước chưa gửi.');
            retryableCount++;
            continue;
          }

          // Lệnh sửa điểm bán đi đúng thứ tự nhập — lệnh trước chưa xong thì lệnh sau chờ.
          if (await _db.isCustomerUpdateHeld(entry)) {
            retryableCount++;
            continue;
          }

          attempted++;
          final status = await _processEntry(entry, currentDeadErrors);
          if (status == _SyncItemStatus.authBlocked) forbidden = _lastAuthBlockForbidden;
          if (status == _SyncItemStatus.success) {
            successCount++;
            succeededEntries.add(entry);
          } else if (status == _SyncItemStatus.dead) {
            // currentDeadErrors already populated
          } else if (status == _SyncItemStatus.retryable) {
            retryableCount++;
          } else if (status == _SyncItemStatus.waitingParent) {
            // Chỉ tra trong máy, chưa gửi gì: trả suất cho mục phía sau — 50 mục con chờ cha không được chặn cả hàng đợi.
            attempted--;
            retryableCount++;
          } else if (status == _SyncItemStatus.authBlocked) {
            retryableCount++;
            debugPrint('[SyncService] Phiên đăng nhập không còn hiệu lực, dừng lô — các mục giữ nguyên chờ đăng nhập lại.');
            sessionRejected = true;
            break pages;
          }
        }
        if (!paged || page.length < batchLimit || attempted >= batchLimit || --pagesLeft <= 0) break;
        page = await _db.getPendingQueueEntries(limit: batchLimit, force: force, afterId: page.last.id);
        if (page.isEmpty) break;
      }

      // Phiên chết thật (làm mới bị từ chối / không có refresh token / bị thu quyền app): đăng xuất CƯỠNG BỨC — giữ
      // nguyên hàng đợi, đúng người đăng nhập lại là gửi tiếp. Không làm thì người dùng kẹt: mục chờ gửi chặn nút đăng
      // xuất, mà gửi thì mãi 401.
      // CHỈ khi phiên đã bị xoá thật (làm mới bị từ chối ⇒ không còn refresh token) hoặc bị thu quyền app — 401 của
      // lần gửi lại sau khi làm mới THÀNH CÔNG thì phiên vẫn sống: chỉ dừng lô, đăng xuất là thu hồi oan token mới.
      if (sessionRejected && (forbidden || await sessionCleared())) {
        try {
          await _ref.read(authViewModelProvider.notifier).forceLogoutSessionRejected(
              forbidden ? const DmsAppForbiddenException().message : null);
        } catch (e) {
          debugPrint('[SyncService] Không đăng xuất cưỡng bức được: $e');
        }
      }

      // Ảnh chấm công LUÔN đi qua hàng đợi kể cả khi có mạng ⇒ lô chỉ có ảnh chấm công là việc thường ngày, không phải
      // "đồng bộ ngoại tuyến": không báo, không tải lại điểm bán/tuyến (chấm công không đổi chúng — 100 NV chấm buổi sáng
      // là 100 lượt tải đủ danh sách thừa, rà soát vòng 7 #24698).
      final onlyAttendancePhotos = succeededEntries.every((e) => e.entity == 'attendance_photo');
      onlyAttendance = succeededEntries.every((e) => e.entity.startsWith('attendance_'));

      if (successCount > 0 && !onlyAttendancePhotos) {
        try {
          final summary = SyncEntityGroupHelper.buildSummaryText(succeededEntries);
          _ref.read(appNotificationServiceProvider).notifyOfflineSyncSuccess(
                successCount: successCount,
                summaryText: summary,
              );
          _ref.invalidate(unreadNotificationCountProvider);
        } catch (_) {}
      }

      // Lượt đẩy có chủ đích (trước check-in / check-out) không báo "còn mục chờ" — chạy mỗi lần bấm.
      if (retryableCount > 0 && onlyCheckoutChildrenOf == null && !onlyVisitLifecycle) {
        try {
          final remainingEntries = await _db.getPendingQueueEntries(limit: 50);
          final grouped = SyncEntityGroupHelper.groupEntries(remainingEntries);
          if (grouped.isNotEmpty) {
            final summary = SyncEntityGroupHelper.buildSummaryText(remainingEntries);
            _ref.read(appNotificationServiceProvider).notifyOfflineQueuePending(
                  pendingCount: grouped.length,
                  summaryText: summary,
                );
            _ref.invalidate(unreadNotificationCountProvider);
          }
        } catch (_) {}
      }

      return SyncResult(
        totalEntries: totalEntries,
        successCount: successCount,
        deadErrors: currentDeadErrors,
        retryableCount: retryableCount,
      );
    } catch (e) {
      debugPrint('[SyncService] Lỗi trong vòng lặp syncQueue: $e');
      return SyncResult(
        totalEntries: 0,
        successCount: successCount,
        deadErrors: currentDeadErrors,
        retryableCount: retryableCount + 1,
      );
    } finally {
      _isSyncing = false;
      _runDone = null;
      runDone.complete();
      // Gửi xong thì không giữ mãi trong máy: mọi lượt (kể cả hàng đợi rỗng) dọn mục done quá hạn giữ (+ tệp ảnh).
      unawaited(_db.purgeDoneEntries().catchError((Object e) {
        debugPrint('[SyncService] Lỗi dọn mục đã gửi: $e');
        return 0;
      }));
      // Chỉ làm mới khi CÓ mục vừa đẩy lên thành công (dữ liệu server vừa đổi: điểm bán mới có id, lượt viếng thăm…).
      // Các lượt tải đủ danh sách chạy cùng lúc đi chung một lượt (CustomerRepositoryImpl._sharedFullFetch).
      // Lượt đẩy CÓ CHỦ ĐÍCH ngay trước check-in / check-out trực tuyến KHÔNG tải lại: tải tuyến chạy song song với lệnh
      // check-in là đối soát chụp danh sách cũ ⇒ coi lượt vừa mở là "đã huỷ trên server" rồi huỷ nó (#24698 vòng 2).
      // Lượt định kỳ kế tiếp / màn gọi sau thao tác lo phần làm mới.
      final targeted = onlyCheckoutChildrenOf != null || onlyVisitLifecycle;
      if (successCount > 0 && !targeted && !onlyAttendance && _ref.read(connectivityProvider).isOnline) {
        try {
          _ref.read(customerViewModelProvider.notifier).loadCustomers(isRefresh: true);
        } catch (_) {}
        try {
          _ref.read(routeApiServiceProvider).getMyRoutes(forceRefresh: true);
        } catch (_) {}
        try {
          _ref.read(routeViewModelProvider.notifier).loadRouteDetail(isRefresh: true);
        } catch (_) {}
        try {
          _ref.read(travelViewModelProvider.notifier).loadMyTravel(refresh: true);
        } catch (_) {}
      }
    }
  }

  /// Ảnh / phiếu của lượt gửi hỏng lặp quá trần thì thôi giữ check-out — mục vẫn thử lại. Bộ đếm nằm trong payload (không
  /// bị "Đồng bộ ngay" đặt lại như `attempts`); chờ lượt cha không tính; chuỗi đã nguội (lần hỏng cuối quá lâu) không tính.
  static bool releasesCheckout(SyncQueueEntry child) =>
      serverFailureChainExhausted(child.payload, nowMs: DateTime.now().millisecondsSinceEpoch);

  /// Xử lý một mục trong hàng đợi
  Future<_SyncItemStatus> _processEntry(
    SyncQueueEntry batchEntry,
    List<SyncDeadError> currentDeadErrors,
  ) async {
    if (_heldForOnline.contains(batchEntry.id)) return _SyncItemStatus.skipped;
    // Đánh dấu sang 'sending' — dòng đã bị xoá / đổi trạng thái sau lúc nạp lô (huỷ lượt chưa gửi…) thì KHÔNG gửi.
    if (!await _db.markSending(batchEntry.id)) return _SyncItemStatus.skipped;
    // Đọc LẠI dòng sau khi giành: lô nạp sẵn tới 50 mục, người dùng có thể đã gộp phần sửa vào payload (sửa điểm bán)
    // trong lúc chờ tới lượt — gửi bản trong RAM là gửi payload cũ rồi markDone, phần sửa mất (rà soát #24698 lỗi 8).
    final entry = await _db.getEntryById(batchEntry.id) ?? batchEntry;

    try {
      if (entry.entity == 'customer' && entry.op == 'create') {
        await _syncCreateCustomer(entry);
      } else if (entry.entity == 'customer' && entry.op == 'update') {
        await _syncUpdateCustomer(entry);
      } else if (entry.entity == 'visit' && entry.op == 'create') {
        await _syncCreateVisit(entry);
      } else if (entry.entity == 'visit_photo' && entry.op == 'upload') {
        await _syncVisitPhoto(entry);
      } else if (entry.entity == 'form_submission' && entry.op == 'create') {
        await _syncSubmitForm(entry);
      } else if (entry.entity == 'visit_material') {
        // Tính năng vật tư tại điểm bán đã gỡ (01/12/2026, máy chủ bỏ endpoint) — thao tác bản cũ còn nằm hàng đợi: xoá
        // (không markDone — sẽ hiện thành "đã gửi" ở nhật ký). Thường đã bị [AppDatabase.purgeRetiredQueueEntries] dọn lúc
        // khởi động; nhánh này cho dòng lọt qua trước lần dọn đó — xoá đúng dòng này (kèm tệp).
        await _db.deleteEntry(entry.id);
        return _SyncItemStatus.skipped;
      } else if (entry.entity == 'visit' && entry.op == 'checkout') {
        await _syncCheckoutVisit(entry);
      } else if (entry.entity == 'visit' && entry.op == 'cancel') {
        await _syncCancelVisit(entry);
      } else if (entry.entity == 'declaration' && entry.op == 'create') {
        await _syncPositionDeclaration(entry);
      } else if (entry.entity == 'attendance_punch' && entry.op == 'create') {
        await _syncAttendancePunch(entry);
      } else if (entry.entity == 'attendance_photo' && entry.op == 'upload') {
        await _syncAttendancePhoto(entry);
      } else {
        // Loại mục bản app này không biết gửi: báo lỗi (dead, thấy ở "Lỗi đồng bộ"), KHÔNG đánh dấu "đã gửi" rồi mất.
        throw AppException('Bản app này không gửi được loại dữ liệu ${entry.entity}/${entry.op}.', 422);
      }
      return _SyncItemStatus.success;
    } on DioException catch (dioErr) {
      if (await _alreadyDone(entry)) return _SyncItemStatus.success;
      return await _guardHandler(entry, () => _handleDioError(entry, dioErr, currentDeadErrors));
    } catch (e) {
      // Lỗi phát sinh SAU markDone (ghi điểm bán trong máy, dọn ảnh… — SqliteException, đầy bộ nhớ): mục ĐÃ lên máy chủ ⇒
      // thành công. Đi nhánh lỗi là lùi lịch (gửi lại) hoặc đánh lỗi oan điểm bán đã lên máy chủ (#26462).
      if (await _alreadyDone(entry)) return _SyncItemStatus.success;
      // Payload hỏng / phản hồi không đọc được (FormatException, TypeError — ném THẲNG từ bước giải mã của app, lỗi mạng
      // và phản hồi lạ qua ApiClient đều đã thành AppException): gửi lại y nguyên vẫn hỏng ⇒ dead kèm câu rõ. Đi nhánh lỗi
      // tạm như trước là thử lại mãi, mục nằm `pending` chặn cả đăng xuất (rà soát 24/11/2026).
      if (e is FormatException || e is TypeError) {
        return await _guardHandler(entry, () async {
          return _handleAppException(
            entry,
            AppException('Dữ liệu hỏng / phản hồi máy chủ không đọc được — không gửi được: $e', 422, 'CORRUPT_DATA'),
            currentDeadErrors,
          );
        });
      }
      return await _guardHandler(
        entry,
        () => e is AppException
            ? _handleAppException(entry, e, currentDeadErrors)
            : _handleGenericError(entry, e),
      );
    }
  }

  /// Mục [entry] đã `done` (lỗi ném ra sau markDone). Đọc hỏng (DB khoá) ⇒ coi như chưa — đi nhánh lỗi như cũ.
  Future<bool> _alreadyDone(SyncQueueEntry entry) async {
    try {
      return (await _db.getEntryById(entry.id))?.state == 'done';
    } catch (_) {
      return false;
    }
  }

  /// Bộ xử lý lỗi tự hỏng (SQLite khoá / đầy bộ nhớ lúc ghi lịch thử lại…): mục KHÔNG được nằm lại `sending` — lượt định
  /// kỳ chỉ nhặt `pending`, mục kẹt tới lần mở app sau (chặn cả đăng xuất lẫn check-out của lượt) và cả lô bị bỏ ngang.
  Future<_SyncItemStatus> _guardHandler(SyncQueueEntry entry, Future<_SyncItemStatus> Function() handle) async {
    try {
      return await handle();
    } catch (e) {
      try {
        // Chỉ dòng còn `sending`: handler hỏng SAU khi đã markDead thì đưa về pending là gửi lại lệnh server đã từ chối.
        if ((await _db.getEntryById(entry.id))?.state == 'sending') await _applyBackoff(entry, e.toString());
      } catch (_) {}
      return _SyncItemStatus.retryable;
    }
  }

  /// Đồng bộ tạo mới khách hàng lên server
  Future<String?> _resolvePhotoToken(String raw) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    // Nếu đã là 32-hex token từ trước
    if (trimmed.length == 32 && !trimmed.contains('/') && !trimmed.contains(r'\')) {
      return trimmed;
    }

    // Nếu là tệp cục bộ cần tải lên
    String cleanPath = trimmed;
    if (cleanPath.startsWith('file://')) {
      try {
        cleanPath = Uri.parse(cleanPath).toFilePath();
      } catch (_) {
        cleanPath = cleanPath.replaceFirst('file://', '');
      }
    }

    var file = File(cleanPath);
    if (!await file.exists()) {
      // iOS đổi UUID thư mục app sau cập nhật/khôi phục: tệp vẫn còn, chỉ đường dẫn tuyệt đối lưu từ trước đã cũ ⇒ dựng
      // lại theo thư mục Documents hiện tại trước khi kết luận là mất.
      final rebased = await OfflinePhotoStore.rebaseToCurrentDocuments(cleanPath);
      if (rebased != null) file = rebased;
    }
    if (!await file.exists()) {
      // Đường dẫn tệp trong máy mà tệp đã mất ⇒ báo lỗi (dead, hiện ở "Lỗi đồng bộ") — bỏ qua là điểm bán lên server
      // thiếu ảnh mà không ai biết (cùng luật ảnh viếng thăm / phiếu / khai báo vị trí). Chuỗi KHÔNG phải đường dẫn
      // (giá trị ô chọn trong `data`, URL) thì trả null để nơi gọi giữ nguyên.
      if (trimmed.startsWith('file://') || await _isAppLocalPath(cleanPath)) {
        throw const AppException('Ảnh điểm bán không còn trên máy, không gửi được.', 410);
      }
      debugPrint('[SyncService] Không phải tệp ảnh trong máy, bỏ qua: $cleanPath');
      return null;
    }

    final preparedFile = await ImageUploadHelper.prepareImageForUpload(file);
    final fileName = ImageUploadHelper.getValidFileName(preparedFile.path);
    final formData = FormData.fromMap({
      'file': await MultipartFile.fromFile(preparedFile.path, filename: fileName),
    });

    // Tuyệt đối không nuốt ngoại lệ mạng (SocketException, DioException) tại đây để SyncService
    // có thể retry khi mạng ổn định, không gửi payload thiếu ảnh lên server gây lỗi 422!
    final res = await _apiClient.postMultipart('/dms/outlet-photos', formData: formData)
        .whenComplete(() => ImageUploadHelper.discardPrepared(source: file, prepared: preparedFile));

    String? token;
    if (res is Map) {
      final d = res['data'];
      if (d is Map) {
        token = d['token']?.toString() ?? d['file_token']?.toString() ?? d['photo_token']?.toString();
      } else if (d is String && d.length == 32) {
        token = d;
      }
      token ??= res['token']?.toString() ?? res['file_token']?.toString() ?? res['photo_token']?.toString();
    }
    // Đã tải lên mà không đọc được token ⇒ lỗi máy chủ (thử lại), không lặng lẽ gửi điểm bán thiếu ảnh.
    if (token == null || token.isEmpty) {
      throw const AppException('Phản hồi tải ảnh điểm bán không hợp lệ từ máy chủ.', 502);
    }
    return token;
  }

  /// Dấu đường dẫn tệp của app trên máy — nhận cả đường dẫn CŨ: iOS đổi UUID thư mục app sau cập nhật/khôi phục, nên
  /// đường dẫn lưu trong hàng đợi từ trước không còn nằm trong thư mục hiện tại; Android có cả bộ nhớ ngoài của app.
  static const _appPathMarkers = [
    '/Containers/Data/Application/',
    '/data/user/',
    '/data/data/',
    '/Android/data/',
    '/offline_customer_photos/',
  ];

  /// [path] là tệp ảnh app tự chụp/chép (vùng lưu riêng của app, hiện tại hoặc theo dấu đường dẫn) — KHÔNG phải chuỗi
  /// khác tình cờ bắt đầu bằng '/' (đường dẫn trên máy chủ kiểu `/media/...`, giá trị ô chọn).
  static Future<bool> _isAppLocalPath(String path) async {
    if (!path.startsWith('/')) return false;
    if (_appPathMarkers.any(path.contains)) return true;
    return (await _appDirs()).any((d) => p.isWithin(d, path));
  }

  /// Thư mục tài liệu / hỗ trợ / tạm của app — tra một lần (mỗi lần tra là một lời gọi kênh nền tảng).
  static List<String>? _appDirsCache;

  static Future<List<String>> _appDirs() async {
    final cached = _appDirsCache;
    if (cached != null) return cached;
    final dirs = <String>[];
    for (final dir in [getApplicationDocumentsDirectory, getApplicationSupportDirectory, getTemporaryDirectory]) {
      try {
        dirs.add((await dir()).path);
      } catch (_) {}
    }
    return _appDirsCache = dirs;
  }

  /// Đồng bộ tạo mới khách hàng lên server theo hợp đồng 30/09/2026
  Future<void> _syncCreateCustomer(SyncQueueEntry entry) async {
    final rawSource = jsonDecode(entry.payload) as Map<String, dynamic>;

    // 1. Phân giải toàn bộ ảnh (tải ảnh cục bộ lên /crm/customer-photos nếu chưa có token 32-hex)
    final resolvedTokens = <String>[];
    final candidatePhotos = <String>[];

    void collectCandidate(dynamic val) {
      if (val == null) return;
      if (val is List) {
        for (final item in val) {
          collectCandidate(item);
        }
      } else if (val is String) {
        final s = val.trim();
        if (s.isNotEmpty && !candidatePhotos.contains(s)) {
          candidatePhotos.add(s);
        }
      }
    }

    collectCandidate(rawSource['photo_tokens']);
    collectCandidate(rawSource['photo_token']);
    collectCandidate(rawSource['photo_file_id']);
    collectCandidate(rawSource['photo']);
    collectCandidate(rawSource['photos']);
    collectCandidate(rawSource['local_photo_paths']);

    // Token ảnh đã tải ở lượt thử TRƯỚC (POST điểm bán hỏng tạm sau khi tải ảnh) — dùng lại thay vì tải lại toàn bộ (#26462).
    final uploaded = customerUploadedTokensOf(rawSource);
    Future<String?> resolve(String raw) async {
      final reused = reusableUploadedToken(uploaded, raw, DateTime.now().millisecondsSinceEpoch);
      if (reused != null) return reused;
      final token = await _resolvePhotoToken(raw);
      if (token != null && token.isNotEmpty && token != raw.trim()) {
        uploaded[raw] = {'token': token, 'at': DateTime.now().millisecondsSinceEpoch};
        // Ghi NGAY từng ảnh — dòng đang `sending` nên lệnh gộp sửa không ghi đè; đọc lại dòng để giữ khoá khác.
        final current = (await _db.getEntryById(entry.id))?.payload ?? entry.payload;
        final stored = jsonDecode(current) as Map<String, dynamic>;
        stored[customerUploadedTokensKey] = uploaded;
        await _db.updatePayload(entry.id, jsonEncode(stored));
      }
      return token;
    }

    for (final candidate in candidatePhotos) {
      final token = await resolve(candidate);
      if (token != null && token.isNotEmpty && !resolvedTokens.contains(token)) {
        resolvedTokens.add(token);
      }
    }

    // Ảnh trên máy của ô động — ô ma trận trưng bày (#24773), ô chụp ảnh tự khai (#24792), ở gốc payload hoặc `data` — đổi
    // ra token; bản chép trên máy dọn ở bước 6.
    final dynamicPhotos = CustomerPayloadHelper.dynamicLocalPhotoPaths(rawSource);
    rawSource.addAll(await CustomerPayloadHelper.resolveDynamicPhotos(rawSource, resolve));

    // Dọn sạch các trường nội bộ của app khỏi rawSource để tránh lọt vào payload gửi lên server
    rawSource.remove('local_photo_paths');
    rawSource.remove('localPhotoPaths');
    rawSource.remove(customerUploadedTokensKey);

    // 2. Sử dụng CustomerPayloadHelper để xây dựng payload chuẩn 25 khoá gốc
    final payloadMap = CustomerPayloadHelper.buildCustomerApiPayload(
      sourceData: rawSource,
      resolvedPhotoTokens: resolvedTokens.isNotEmpty ? resolvedTokens : null,
      clientUuid: entry.clientUuid,
      isOfflineSync: true,
    );

    // Nghiệp vụ 21/10/2026: tạo điểm bán = server tự ghi một lượt viếng thăm (visit_kind = new_outlet).
    // Gửi kèm đồng hồ hàng đợi (§9.1, cùng cách check-in/check-out) để lượt rơi ĐÚNG giờ/ngày bấm tạo,
    // kể cả khi hôm sau mới có mạng. Ba khoá này KHÔNG lấy từ dữ liệu nguồn (helper chặn), chỉ gắn ở đây.
    final queuedSec = SystemClock.calculateQueuedSeconds(
      createdElapsedMs: entry.createdElapsed,
      entryBootId: entry.bootId,
    );
    if (queuedSec != null) {
      payloadMap['queued_seconds'] = queuedSec;
    }
    payloadMap['client_boot_id'] = entry.bootId;
    payloadMap['client_time'] = DateTime.fromMillisecondsSinceEpoch(entry.createdAt).toIso8601String();

    // 3. Gửi lên API /dms/outlets kèm client_uuid
    final response = await _postMarkingMaybeOnServer(entry, '/dms/outlets', payloadMap);

    int? serverId;
    String? serverCode;
    String? serverType;
    int? newOutletVisitId;
    Map<String, dynamic>? phanHoiTao;

    if (response is Map<String, dynamic>) {
      final data = response['data'] is Map<String, dynamic>
          ? response['data'] as Map<String, dynamic>
          : response;
      phanHoiTao = data;

      if (data['id'] != null) {
        serverId = int.tryParse(data['id'].toString());
      }
      if (data['code'] != null) {
        serverCode = data['code'].toString();
      }
      serverType = OutletContract.read(data, '_type_name')?.toString() ??
          OutletContract.read(data, '_type_code')?.toString() ??
          OutletContract.read(data, '_type')?.toString() ??
          data['type']?.toString();
      newOutletVisitId = int.tryParse(data['new_outlet_visit_id']?.toString() ?? '');
    }

    // 4. Đánh dấu hoàn thành trong hàng đợi (§3.2, §4.3, §7)
    // Server trả về 200 kèm created: false (trùng client_uuid) cũng là thành công. 2xx KHÔNG có mã (trang Wi-Fi đòi đăng
    // nhập trả 200 HTML…) thì CHƯA xong: lệnh sửa / lượt viếng thăm của điểm bán chờ mã này (#24401, #25875).
    if (serverId == null || serverId <= 0) throw _missingServerIdError('điểm bán');
    await _db.markDone(entry.id, serverId: serverId);

    // 5. Cập nhật trạng thái 'synced' trong bảng khách hàng cục bộ
    String? updatedDynamicFieldsJson;
    try {
      final existingRows = await (_db.select(_db.localCustomers)..where((tbl) => tbl.clientUuid.equals(entry.clientUuid))).get();
      if (existingRows.isNotEmpty) {
        final row = existingRows.first;
        Map<String, dynamic> dyn = {};
        if (row.dynamicFieldsJson.isNotEmpty) {
          dyn = jsonDecode(row.dynamicFieldsJson) as Map<String, dynamic>;
        }
        if (resolvedTokens.isNotEmpty) {
          dyn['photo_tokens'] = resolvedTokens;
          dyn['photo_urls'] = resolvedTokens;
          dyn['photo_url'] = resolvedTokens.first;
          dyn['photo_token'] = resolvedTokens.first;
        }
        updatedDynamicFieldsJson = jsonEncode(dyn);
      }
    } catch (_) {}

    await _db.markCustomerSynced(
      entry.clientUuid,
      serverId,
      code: serverCode,
      type: serverType,
      dynamicFieldsJson: updatedDynamicFieldsJson,
    );
    // Nhóm người liên hệ + phiên bản máy chủ (#26311) — lệnh sửa xếp sau gửi đúng bản gốc; còn lệnh sửa chờ thì giữ bản máy.
    await _applyServerContacts(entry.clientUuid, serverId, phanHoiTao);
    try {
      _ref.read(customerViewModelProvider.notifier).loadCustomers(isRefresh: true);
    } catch (_) {}
    // Server vừa ghi lượt "Tạo điểm bán" ⇒ tải lại tuyến để điểm bán hiện "Đã ghé" (tiến độ tuyến)
    if (newOutletVisitId != null) {
      try {
        _ref.read(routeViewModelProvider.notifier).loadRouteDetail(isRefresh: true);
      } catch (_) {}
    }

    // 6. Dọn dẹp tệp ảnh offline tạm sau khi đã đồng bộ thành công lên server, trừ
    // tệp lệnh khác / điểm bán trong máy còn trỏ tới.
    await _deleteOfflineCustomerPhotos([...candidatePhotos, ...dynamicPhotos], entry.id);

    debugPrint('[SyncService] Đồng bộ khách hàng thành công! UUID: ${entry.clientUuid}, Server ID: $serverId');
  }

  /// Đồng bộ Cập nhật điểm bán lên server (§7 PATCH /crm/customers/{id})
  Future<void> _syncUpdateCustomer(SyncQueueEntry entry) async {
    int? serverId = entry.serverId;
    if (serverId == null || serverId <= 0) {
      if (entry.clientUuid.startsWith('server_')) {
        serverId = int.tryParse(entry.clientUuid.replaceFirst('server_', ''));
      }
    }

    SyncQueueEntry? createEntry;
    if (serverId == null || serverId <= 0) {
      // Lệnh sửa xếp khi dòng TẠO điểm bán còn đang gửi (customer_local_data_source.updateCustomerOffline): lấy mã server
      // từ dòng tạo / bảng điểm bán trong máy. Bản cũ đánh dấu "đã gửi" luôn ⇒ mất phần sửa không báo.
      createEntry = await _db.getEntryByClientUuid(entry.clientUuid);
      if (createEntry != null && createEntry.id != entry.id && (createEntry.serverId ?? 0) > 0) {
        serverId = createEntry.serverId;
      } else {
        final localCust = await (_db.select(_db.localCustomers)
              ..where((tbl) => tbl.clientUuid.equals(entry.clientUuid))
              ..limit(1))
            .getSingleOrNull();
        if (localCust?.id != null && localCust!.id! > 0) serverId = localCust.id;
      }
    }

    if (serverId == null || serverId <= 0) {
      debugPrint('[SyncService] Chưa có serverId để cập nhật khách hàng: ${entry.clientUuid}');
      final parent = (createEntry != null && createEntry.id != entry.id && createEntry.op == 'create') ? createEntry : null;
      _throwParentUnresolved(entry, parent, 'Chưa có mã điểm bán trên máy chủ để gửi phần sửa',
          parentUuid: entry.clientUuid);
    }

    final payload = jsonDecode(entry.payload) as Map<String, dynamic>;

    // Xử lý photo_tokens nếu có đường dẫn cục bộ cần upload
    if (payload['photo_tokens'] is List) {
      final rawTokens = payload['photo_tokens'] as List;
      final resolved = <String>[];
      for (final t in rawTokens) {
        final res = await _resolvePhotoToken(t.toString());
        if (res != null) resolved.add(res);
      }
      payload['photo_tokens'] = resolved;
    }

    // Ảnh ô động (ô ma trận #24773, ô chụp ảnh tự khai #24792) chụp lúc mất mạng (đường dẫn máy) ⇒ đổi ra token trước khi
    // PATCH; dọn bản chép trên máy sau khi PATCH xong.
    final dynamicPhotos = CustomerPayloadHelper.dynamicLocalPhotoPaths(payload);
    payload.addAll(await CustomerPayloadHelper.resolveDynamicPhotos(payload, _resolvePhotoToken));

    // Lượt sửa từ HÀNG ĐỢI ngoại tuyến (#24331): server nới phép kiểm (bỏ mục `erp_link_changes` sai thay vì 4xx — 4xx làm hàng
    // đợi bỏ hẳn lần sửa, mất cả các ô khác đã sửa). Cờ RIÊNG của request — `is_offline_sync` là CỘT của điểm bán, gửi là ghi đè.
    payload['offline_queue'] = true;
    // Giờ bấm thật (§9.1): server dựng mốc đo ô ma trận SOS — số đo sau thắng, như phiếu khảo sát (#24698 vòng 8). Không
    // gửi `client_boot_id`: form sửa điểm bán từ chối khoá lạ.
    final queuedSec = SystemClock.calculateQueuedSeconds(
      createdElapsedMs: entry.createdElapsed,
      entryBootId: entry.bootId,
    );
    if (queuedSec != null) payload['queued_seconds'] = queuedSec;
    payload['client_time'] = DateTime.fromMillisecondsSinceEpoch(entry.createdAt).toIso8601String();
    final resp = await _apiClient.patch('/dms/outlets/$serverId', data: OutletContract.toWire(payload));
    await _db.markDone(entry.id, serverId: serverId);
    final kq = resp is Map && resp['data'] is Map ? Map<String, dynamic>.from(resp['data'] as Map) : null;
    if (await _applyServerContacts(entry.clientUuid, serverId, kq) && kq?['contacts_stale'] == true) {
      // Máy chủ giữ nhóm người liên hệ khác bản đã gửi (người khác sửa xen giữa) ⇒ nạp lại danh sách để màn hiện bản thật.
      try {
        _ref.read(customerViewModelProvider.notifier).loadCustomers(isRefresh: true);
      } catch (_) {}
    }
    await _deleteOfflineCustomerPhotos(dynamicPhotos, entry.id);
    debugPrint('[SyncService] Đồng bộ CẬP NHẬT khách hàng thành công! ID: $serverId, UUID: ${entry.clientUuid}');
  }

  /// Ghi nhóm người liên hệ + phiên bản từ phản hồi [kq] (`data` của POST / PATCH) sau khi lệnh đã xong (#26311) — CHỈ khi có ĐỦ
  /// cả hai; rào lệnh sửa còn chờ ở [AppDatabase.applyServerContacts]. Lỗi ghi máy không làm hỏng lệnh đã gửi (trả `false`).
  Future<bool> _applyServerContacts(String clientUuid, int serverId, Map<String, dynamic>? kq) async {
    final v = int.tryParse('${kq?['contacts_version'] ?? ''}');
    final rows = kq?['contacts_rows'];
    if (v == null || rows is! List) return false;
    try {
      return await _db.applyServerContacts(
          serverId: serverId, clientUuid: clientUuid, version: v, rows: rows, groupCode: kContactsGroupCode);
    } catch (e) {
      debugPrint('[SyncService] Ghi nhóm liên hệ máy chủ cho điểm bán #$serverId lỗi: $e');
      return false;
    }
  }

  /// Xoá bản chép ảnh điểm bán (`offline_customer_photos`) của dòng [entryId] vừa gửi xong — bỏ qua tệp dòng hàng đợi
  /// khác chưa xong / điểm bán trong máy còn trỏ tới ([AppDatabase.referencedFilePaths], #24698 vòng 4, C2). Ảnh ô ma trận
  /// thường còn trong điểm bán trong máy tới lần tải danh sách sau ⇒ để quét dọn ảnh tạm (LocalHistoryRetention) xoá.
  Future<void> _deleteOfflineCustomerPhotos(List<String> paths, int entryId) async {
    final own = paths.where((p) => p.contains('offline_customer_photos')).toList();
    if (own.isEmpty) return;
    final needed = (await _db.referencedFilePaths(unfinishedOnly: true, exceptId: entryId)).map(p.basename).toSet();
    await deleteOfflineCustomerPhotos(own.where((x) => !needed.contains(p.basename(x))).toList());
  }

  /// Giờ máy LÚC BẤM (ms) của check-in/check-out — `client_time` trong payload; thiếu thì lúc xếp hàng. Lúc xếp hàng có thể
  /// muộn ~30s (dòng được xếp SAU lượt gửi trực tuyến vừa hỏng), nên ưu tiên `client_time`.
  static int _tapWallMs(Map<String, dynamic> payload, SyncQueueEntry entry) =>
      DateTime.tryParse(payload['client_time']?.toString() ?? '')?.millisecondsSinceEpoch ?? entry.createdAt;

  /// POST dòng TẠO [entry] (lượt viếng thăm / điểm bán), gắn dấu [queueMaybeOnServerKey] NGAY TRƯỚC khi gửi: hỏng giữa
  /// chừng (quá giờ, mất phản hồi) thì huỷ lượt / xoá điểm bán không xoá thẳng dòng, lần sửa điểm bán không gộp vào nó
  /// (#24698 lỗi 6, vòng 3). Lỗi CHẮC CHẮN server chưa ghi (chưa kết nối được; 4xx trừ 408/409/429 — kể cả 401 phiên hết
  /// hạn) ⇒ gỡ dấu vừa gắn.
  Future<dynamic> _postMarkingMaybeOnServer(SyncQueueEntry entry, String path, Map<String, dynamic> body,
      {bool? alreadyMarked}) async {
    final markedNow = !(alreadyMarked ?? queueMaybeOnServer(entry.payload));
    // Đọc lại dòng: lượt gửi có thể đã ghi token ảnh vào payload (#26462) — dựng từ `entry.payload` là đè mất.
    final before = markedNow ? ((await _db.getEntryById(entry.id))?.payload ?? entry.payload) : null;
    if (markedNow) {
      final stored = jsonDecode(before!) as Map<String, dynamic>;
      await _db.updatePayload(entry.id, jsonEncode({...stored, queueMaybeOnServerKey: true}));
    }
    try {
      return await _apiClient.post(path, data: OutletContract.toWire(body));
    } catch (e) {
      final notWritten = (e is NetworkException && !e.mayHaveReachedServer) ||
          (e is AppException &&
              e is! NetworkException &&
              e.statusCode != null &&
              e.statusCode! >= 400 &&
              e.statusCode! < 500 &&
              !const {408, 409, 429}.contains(e.statusCode));
      if (markedNow && notWritten) await _db.updatePayload(entry.id, before!);
      rethrow;
    }
  }

  /// Đồng bộ Check-in viếng thăm lên server (§3 & §9)
  Future<void> _syncCreateVisit(SyncQueueEntry entry) async {
    final payload = jsonDecode(entry.payload) as Map<String, dynamic>;
    final markedMaybeOnServer = payload[queueMaybeOnServerKey] == true;
    payload.remove(openVisitCountKey);
    payload.remove(openVisitBlockerKey);
    payload.remove(queueMaybeOnServerKey);
    payload['is_offline_sync'] = true;
    payload['client_uuid'] = entry.clientUuid;

    // Nếu customer_id là ID âm hoặc chưa có, tìm theo customer_client_uuid hoặc parentUuid (§5.3)
    int? customerId;
    if (payload['customer_id'] != null) {
      customerId = int.tryParse(payload['customer_id'].toString());
    }
    final customerUuid = payload['customer_client_uuid']?.toString() ?? entry.parentUuid;
    if (customerId == null || customerId <= 0) {
      if (customerUuid != null && customerUuid.isNotEmpty) {
        final parentCustomer = await _db.getEntryByClientUuid(customerUuid);
        if (parentCustomer != null && parentCustomer.serverId != null && parentCustomer.serverId! > 0) {
          payload['customer_id'] = parentCustomer.serverId;
        } else {
          // Dự phòng kiểm tra bảng LocalCustomers nếu hàng đợi đồng bộ đã được dọn
          final localCust = await (_db.select(_db.localCustomers)
                ..where((tbl) => tbl.clientUuid.equals(customerUuid))
                ..limit(1))
              .getSingleOrNull();
          if (localCust != null && localCust.id != null && localCust.id! > 0) {
            payload['customer_id'] = localCust.id;
          } else {
            _throwParentUnresolved(entry, parentCustomer, 'Chưa có serverId của điểm bán cha cho lượt viếng thăm', parentUuid: customerUuid);
          }
        }
      } else {
        throw const AppException('Lượt viếng thăm thiếu mã điểm bán hợp lệ để mở lượt', 422);
      }
    }

    // Tính queued_seconds từ hardware clock (§9.1)
    final queuedSec = SystemClock.calculateQueuedSeconds(
      createdElapsedMs: entry.createdElapsed,
      entryBootId: entry.bootId,
      wallFallbackCreatedAtMs: _tapWallMs(payload, entry), // máy khởi động lại ⇒ theo giờ máy (#24698 lỗi 4)
    );
    if (queuedSec != null) {
      payload['queued_seconds'] = queuedSec;
    }
    payload['client_boot_id'] = entry.bootId;

    // Đánh dấu "có thể đã tới server" NGAY TRƯỚC khi gửi (sau mọi bước có thể dừng mà chưa gửi, vd chờ điểm bán cha): hỏng
    // giữa chừng (quá giờ, mất phản hồi) thì huỷ lượt không được xoá thẳng dòng này nữa (#24698 lỗi 6).
    final response = await _postMarkingMaybeOnServer(entry, '/dms/visits', payload, alreadyMarked: markedMaybeOnServer);

    int? serverId;
    if (response is Map<String, dynamic>) {
      final data = response['data'];
      if (data is Map<String, dynamic> && data['id'] != null) {
        serverId = int.tryParse(data['id'].toString());
      }
    }
    // 2xx KHÔNG có mã (trang Wi-Fi đòi đăng nhập trả 200 HTML…) thì CHƯA xong: ảnh / phiếu / check-out chờ mã lượt (#25875).
    if (serverId == null || serverId <= 0) throw _missingServerIdError('check-in');

    await _db.markDone(entry.id, serverId: serverId);

    // Cập nhật serverId cho lượt viếng thăm trong cache cục bộ — CHỈ theo clientUuid: khớp thêm "id < 0" là gán mã
    // của lượt A cho lượt offline B đang mở (nhiều lượt offline cùng chờ mạng), ảnh/check-out của B đổ vào A.
    // Lượt ở điểm bán tạo ngoại tuyến (customerId 0) nhận luôn id server của điểm bán vừa tra được (#24698 vòng 2).
    final resolvedCustomerId = int.tryParse(payload['customer_id']?.toString() ?? '') ?? 0;
    VisitEntity withServerIds(VisitEntity v) => v.copyWith(
          id: serverId,
          customerId: v.customerId <= 0 && resolvedCustomerId > 0 ? resolvedCustomerId : null,
        );
    try {
      final store = _visitStoreOf(entry);
      await store.updateVisit((v) => v.clientUuid == entry.clientUuid, withServerIds);
      final updatedActive = await store.updateActive((v) => v.clientUuid == entry.clientUuid, withServerIds);
      // Màn tuyến / check-in là của người ĐANG đăng nhập — lượt của người trước (đổi tài khoản giữa lúc gửi) không đổ vào.
      if (updatedActive != null && _isCurrentOwner(entry)) {
        try {
          _ref.read(routeViewModelProvider.notifier).setActiveVisit(updatedActive);
        } catch (_) {}
        try {
          _ref
              .read(checkInViewModelProvider.notifier)
              .syncServerVisitId(serverId, clientUuid: entry.clientUuid, customerId: resolvedCustomerId);
        } catch (_) {}
        try {
          // §1.3 SPEC-2026-10-18: Tải lại biểu mẫu khảo sát ngay khi đồng bộ xong check-in ngoại tuyến
          _ref
              .read(checkInViewModelProvider.notifier)
              .loadSurveyForms(updatedActive.customerId);
        } catch (_) {}
      }
    } catch (err) {
      debugPrint('[SyncService] Cập nhật local visit serverId lỗi: $err');
    }

    debugPrint('[SyncService] Đồng bộ Check-in thành công! UUID: ${entry.clientUuid}, Server ID: $serverId');
  }

  /// Tải ảnh viếng thăm ngoại tuyến lên server (§4.1 & §9)
  Future<void> _syncVisitPhoto(SyncQueueEntry entry) async {
    final payload = jsonDecode(entry.payload) as Map<String, dynamic>;
    int? visitId;
    if (payload['visit_id'] != null) {
      visitId = int.tryParse(payload['visit_id'].toString());
    }

    // Nếu visitId là ID âm hoặc chưa có, tìm theo parentUuid
    SyncQueueEntry? parent;
    if ((visitId == null || visitId <= 0) && entry.parentUuid != null) {
      parent = await _db.getEntryByClientUuid(entry.parentUuid!);
      if (parent != null && parent.serverId != null && parent.serverId! > 0) {
        visitId = parent.serverId;
      }
    }

    if (visitId == null || visitId <= 0) {
      _throwParentUnresolved(entry, parent, 'Chưa có serverId của lượt viếng thăm cha');
    }

    // Mất tệp ảnh ⇒ báo lỗi (dead, hiện ở "Lỗi đồng bộ"), KHÔNG đánh dấu "đã gửi" — lượt sẽ thiếu ảnh mà không ai biết.
    final file = await OfflinePhotoStore.existingFile(entry.localPath);
    if (file == null) {
      throw const AppException('Tệp ảnh viếng thăm không còn trên máy, không gửi được.', 410);
    }

    final preparedFile = await ImageUploadHelper.prepareImageForUpload(file);
    final fileName = ImageUploadHelper.getValidFileName(preparedFile.path);

    final formMap = <String, dynamic>{
      // fromFile: đọc theo luồng khi gửi, không giữ cả tệp ảnh trong RAM (như các chỗ gửi ảnh khác).
      'file': await MultipartFile.fromFile(preparedFile.path, filename: fileName),
      'photo_type': payload['photo_type'] ?? 'other',
    };
    if (payload['lat'] != null) formMap['lat'] = payload['lat'];
    if (payload['lng'] != null) formMap['lng'] = payload['lng'];
    if (payload['taken_at'] != null) formMap['taken_at'] = payload['taken_at'];

    final formData = FormData.fromMap(formMap);
    final res = await _apiClient.postMultipart('/dms/visits/$visitId/photos', formData: formData)
        .whenComplete(() => ImageUploadHelper.discardPrepared(source: file, prepared: preparedFile));

    // Giữ mã ảnh server: xoá ảnh đã gửi xong (màn check-in, ảnh mang mã âm của dòng hàng đợi) phải xoá cả trên server.
    final data = res is Map ? res['data'] : null;
    await _db.markDone(entry.id, serverId: data is Map && data['id'] is num ? (data['id'] as num).toInt() : null);

    // Chỉ xoá khi không dòng hàng đợi chưa xong nào khác còn trỏ cùng tệp (so TÊN tệp, cùng luật
    // [_deleteOfflineCustomerPhotos]) — xoá ngang là mục kia chết 410 "mất tệp" (rà soát 24/11/2026).
    if (file.path.contains('offline_visit_photos')) {
      try {
        final needed = (await _db.referencedFilePaths(unfinishedOnly: true, exceptId: entry.id)).map(p.basename).toSet();
        if (!needed.contains(p.basename(file.path)) && await file.exists()) await file.delete();
      } catch (err) {
        debugPrint('[SyncService] Xoá file lỗi: $err');
      }
    }

    debugPrint('[SyncService] Tải ảnh viếng thăm lên thành công cho lượt #$visitId');
  }

  /// Đồng bộ Check-out viếng thăm lên server (§7 & §9)
  Future<void> _syncCheckoutVisit(SyncQueueEntry entry) async {
    final payload = jsonDecode(entry.payload) as Map<String, dynamic>;
    int? visitId;
    if (payload['visit_id'] != null) {
      visitId = int.tryParse(payload['visit_id'].toString());
    }

    // Nếu visitId là ID âm hoặc chưa có, tìm theo parentUuid
    SyncQueueEntry? parent;
    if ((visitId == null || visitId <= 0) && entry.parentUuid != null) {
      parent = await _db.getEntryByClientUuid(entry.parentUuid!);
      if (parent != null && parent.serverId != null && parent.serverId! > 0) {
        visitId = parent.serverId;
      }
    }

    if (visitId == null || visitId <= 0) {
      _throwParentUnresolved(entry, parent, 'Chưa có serverId của lượt viếng thăm cha để check-out');
    }

    payload['is_offline_sync'] = true;

    // Tính queued_seconds từ hardware clock (§9.1)
    final queuedSec = SystemClock.calculateQueuedSeconds(
      createdElapsedMs: entry.createdElapsed,
      entryBootId: entry.bootId,
      wallFallbackCreatedAtMs: _tapWallMs(payload, entry), // máy khởi động lại ⇒ theo giờ máy (#24698 lỗi 4)
    );
    if (queuedSec != null) {
      payload['queued_seconds'] = queuedSec;
    }
    payload['client_boot_id'] = entry.bootId;

    try {
      await _apiClient.post(
        '/dms/visits/$visitId/checkout',
        data: payload,
      );
      await _db.markDone(entry.id);
      debugPrint('[SyncService] Đồng bộ Check-out thành công cho lượt #$visitId');
      try {
        _ref.read(travelViewModelProvider.notifier).loadMyTravel(refresh: true);
      } catch (_) {}
    } catch (e) {
      // Chỉ câu lỗi NGHIỆP VỤ (422) mới được đọc là "lượt đã đóng" — 403/5xx mà câu lỗi lỡ chứa cụm này thì không (cùng luật
      // [_handleErrorByStatus]); đánh nhầm là xoá gói check-out trong khi lượt vẫn mở trên server.
      final raw = e.toString();
      final rule = e is AppException && e.statusCode == 422;
      // Server trả 422 "đã check-out rồi" / "đã đóng" ⇒ coi là thành công theo §9
      if (rule && (raw.contains('đã check-out rồi') || raw.contains('đã đóng'))) {
        await _db.markDone(entry.id);
        debugPrint('[SyncService] Lượt #$visitId đã được đóng trước đó, đánh dấu hoàn tất.');
        return;
      }
      // Lượt đã bị HUỶ (từ máy khác / trước khi gói này tới — #24895): §7 API-VIENG-THAM coi như xong, và lượt trong máy
      // phải hiện "đã huỷ" chứ không phải "đã check-out".
      if (rule && (raw.contains('đã bị huỷ') || raw.contains('đã bị hủy'))) {
        // Ghi xuống kho lượt trong máy TRƯỚC khi đóng mục (app bị kill giữa chừng thì mục còn đó, lần sau ghi lại) — không
        // chỉ state tuyến: mở lại app thì lượt vẫn phải là "đã huỷ".
        try {
          await _visitStoreOf(entry).markCancelled(visitId, clientUuid: entry.parentUuid);
        } catch (_) {}
        await _db.markDone(entry.id);
        if (_isCurrentOwner(entry)) {
          try {
            _ref.read(routeViewModelProvider.notifier).markVisitCancelledLocally(visitId, clientUuid: entry.parentUuid);
          } catch (_) {}
        }
        debugPrint('[SyncService] Lượt #$visitId đã bị huỷ trên server, bỏ gói check-out.');
        return;
      }
      rethrow;
    }
  }

  /// Đồng bộ Huỷ lượt viếng thăm ngoại tuyến lên server (§3.4 HUY-LUOT-VIENG-THAM-2026-09-30)
  Future<void> _syncCancelVisit(SyncQueueEntry entry) async {
    final payload = jsonDecode(entry.payload) as Map<String, dynamic>;
    int? visitId;
    if (payload['visit_id'] != null) {
      visitId = int.tryParse(payload['visit_id'].toString());
    }

    // Nếu visitId là ID âm hoặc chưa có, tìm theo parentUuid
    if ((visitId == null || visitId <= 0) && entry.parentUuid != null) {
      final parent = await _db.findVisitQueueEntry(entry.parentUuid!);
      if (parent != null && parent.serverId != null && parent.serverId! > 0) {
        visitId = parent.serverId;
      } else if (parent != null && (parent.state == 'pending' || parent.state == 'sending')) {
        // Huỷ lúc check-in còn đang gửi dở: CHỜ check-in có mã server rồi mới huỷ — đánh dấu xong ở đây là để lượt
        // treo trên server khi check-in lên tới nơi.
        throw const _ParentPendingException('Chờ check-in của lượt lên server rồi mới huỷ');
      } else if (parent != null && parent.state == 'done') {
        // Check-in ĐÃ lên server mà máy không giữ được mã lượt: không huỷ được — báo lỗi (hiện ở "Lỗi đồng bộ") thay vì
        // đánh dấu xong để lượt mở treo trên server mà không ai biết.
        throw const AppException('Không xác định được lượt viếng thăm trên máy chủ để huỷ — báo quản lý đóng lượt.', 410);
      }
    }

    if (visitId == null || visitId <= 0) {
      debugPrint('[SyncService] Hủy lượt không có serverId hợp lệ: $visitId, đánh dấu hoàn tất.');
      await _db.markDone(entry.id);
      return;
    }

    try {
      await _apiClient.post('/dms/visits/$visitId/cancel');
      await _db.markDone(entry.id);

      // Cập nhật trạng thái đã huỷ trong cache cục bộ
      try {
        await _visitStoreOf(entry).markCancelled(visitId, clientUuid: entry.parentUuid);
      } catch (err) {
        debugPrint('[SyncService] Lỗi cập nhật local visit sau khi huỷ: $err');
      }

      if (_isCurrentOwner(entry)) {
        try {
          _ref.read(routeViewModelProvider.notifier).markVisitCancelledLocally(visitId, clientUuid: entry.parentUuid);
        } catch (_) {}
      }

      debugPrint('[SyncService] Đồng bộ Huỷ lượt thành công cho lượt #$visitId');
    } catch (e) {
      final refusal = _cancelRefusalOf(e);
      // Server đã ĐÓNG (check-out) lượt — lệnh huỷ xong việc nhưng lượt KHÔNG bị huỷ (#25195).
      if (refusal == _CancelRefusal.checkedOut) {
        await _restoreClosedVisit(entry, visitId);
        await _db.markDone(entry.id);
        debugPrint('[SyncService] Lượt #$visitId đã check-out trên server, không huỷ được — bỏ lệnh huỷ, giữ lượt đã check-out.');
        return;
      }
      // Server idempotent (§3.4): server báo lượt đã huỷ, hoặc 404 lượt không còn ⇒ coi là thành công.
      if (refusal == _CancelRefusal.alreadyCancelled ||
          // Mã HTTP, KHÔNG dò chuỗi '404': câu lỗi mạng mang mã tra cứu hex ngẫu nhiên có thể chứa '404' (#24698 vòng 4).
          // 404 trang của proxy (Traefik lúc nạp lại ingress) KHÔNG phải "lượt không còn" (rà soát 24/11/2026).
          (e is AppException && e.statusCode == 404 && e.code != nonApiResponseCode)) {
        // Cùng nhánh check-out: ghi "đã huỷ" xuống kho lượt trong máy trước khi đóng mục, không chỉ state tuyến.
        try {
          await _visitStoreOf(entry).markCancelled(visitId, clientUuid: entry.parentUuid);
        } catch (_) {}
        await _db.markDone(entry.id);
        if (_isCurrentOwner(entry)) {
          try {
            _ref.read(routeViewModelProvider.notifier).markVisitCancelledLocally(visitId, clientUuid: entry.parentUuid);
          } catch (_) {}
        }
        debugPrint('[SyncService] Lượt #$visitId đã được đóng/huỷ trước đó trên server, đánh dấu hoàn tất.');
        return;
      }
      rethrow;
    }
  }

  /// Phân loại câu từ chối của lệnh huỷ lượt — MỘT nơi cho cả [_syncCancelVisit] lẫn luật chung [_handleErrorByStatus]
  /// (hai danh sách cụm từ lệch nhau là một ca bị coi "xong" mà không xử lý trạng thái lượt, #25195). Chỉ câu lỗi NGHIỆP VỤ
  /// (422) mới được dò chữ — 403/5xx lỡ chứa "đã huỷ" thì không: đánh nhầm là lượt hiện "đã huỷ" trong khi vẫn mở trên server.
  /// Xét "đã check-out" TRƯỚC: câu của server là "đã check-out rồi, không huỷ được nữa" (VisitService::cancel).
  static _CancelRefusal? _cancelRefusalOf(Object e) {
    if (e is! AppException || e.statusCode != 422) return null;
    final raw = e.toString().toLowerCase();
    const checkedOut = [
      'đã check out', 'đã checkout', 'đã check-out', 'đã đóng', 'không hủy được', 'không huỷ được',
      'already checked out', 'cannot be cancelled',
    ];
    const cancelled = ['đã bị huỷ', 'đã huỷ', 'đã bị hủy', 'đã hủy', 'already cancelled', 'already closed'];
    if (checkedOut.any(raw.contains)) return _CancelRefusal.checkedOut;
    if (cancelled.any(raw.contains)) return _CancelRefusal.alreadyCancelled;
    return null;
  }

  /// Lệnh huỷ tới lượt server ĐÃ check-out: ghi bản ĐÃ ĐÓNG vào máy — KHÔNG chỉ gỡ dấu huỷ (không có giờ check-out thì lượt
  /// đọc là "đang viếng thăm"). Lấy bản server (danh sách lượt của ngày đó); không tải được ⇒ đánh dấu đã đóng bằng giờ
  /// máy, lần tải tuyến sau ghi đè bằng bản server (không còn dấu huỷ chặn [VisitLocalStore.saveVisits]). Báo tuyến ngay —
  /// lượt gửi có chủ đích (trước check-in) không tải lại tuyến.
  Future<void> _restoreClosedVisit(SyncQueueEntry entry, int visitId) async {
    try {
      final store = _visitStoreOf(entry);
      final uuid = (entry.parentUuid?.isNotEmpty ?? false) ? entry.parentUuid : null;
      bool same(VisitEntity v) => v.id == visitId || (uuid != null && v.clientUuid == uuid);
      VisitEntity? local;
      for (final v in await store.getAll()) {
        if (same(v)) {
          local = v;
          break;
        }
      }
      final day = local?.visitDate ??
          (local?.checkinAt == null ? null : local!.checkinAt!.toIso8601String().substring(0, 10));
      VisitEntity? closed;
      try {
        final list = await _ref.read(visitApiServiceProvider).getMyVisits(dateFrom: day, dateTo: day);
        for (final v in list) {
          if (v.id == visitId && v.checkoutAt != null) {
            closed = v.copyWith(clientUuid: v.clientUuid ?? local?.clientUuid);
            break;
          }
        }
      } catch (e) {
        debugPrint('[SyncService] Không tải được lượt #$visitId đã check-out: $e');
      }
      if (closed == null && local != null) {
        final json = {...local.toJson(), 'cancelled_at': null};
        json['checkout_at'] ??= DateTime.now().toIso8601String();
        closed = VisitEntity.fromJson(json);
      }
      if (closed == null) return;
      await store.saveVisit(closed);
      await store.clearActiveIf(visitId, uuid);
      if (_isCurrentOwner(entry)) {
        try {
          _ref.read(routeViewModelProvider.notifier).replaceVisitLocally(closed);
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('[SyncService] Lỗi ghi lượt #$visitId đã check-out vào máy: $e');
    }
  }

  /// Bộ đệm lượt trong máy của CHỦ dòng hàng đợi [entry] (#24728): đổi tài khoản giữa lúc gửi thì kết quả vẫn ghi vào ngăn
  /// của người bấm, không rơi vào bộ đệm người mới. Dòng đời cũ không ghi chủ ⇒ chủ hiện tại. Lệnh huỷ lượt A tới server
  /// SAU khi nhân viên đã check-in lượt B ⇒ [VisitLocalStore.markCancelled] chỉ bỏ "lượt đang mở" khi CHÍNH là lượt A.
  static VisitLocalStore _visitStoreOf(SyncQueueEntry entry) => VisitLocalStore(entry.ownerUserId);

  /// Dòng [entry] thuộc người đang đăng nhập (hoặc dòng đời cũ không ghi chủ) — mới được đổ vào state màn hình.
  bool _isCurrentOwner(SyncQueueEntry entry) => entry.ownerUserId == null || entry.ownerUserId == _db.ownerUserId;

  /// Tải một ảnh lên [path] (kho ảnh tạm của biểu mẫu / khai báo vị trí), trả token. KHÔNG nuốt lỗi: lỗi mạng/5xx ném
  /// ra để cả mục thử lại — nuốt thì phiếu đi lên thiếu ảnh (hoặc mang đường dẫn trên máy ⇒ 422 ⇒ mất phiếu).
  Future<String> _uploadTempPhoto(String path, File file) async {
    final preparedFile = await ImageUploadHelper.prepareImageForUpload(file);
    final fileName = ImageUploadHelper.getValidFileName(preparedFile.path);

    final formData = FormData.fromMap({
      'file': await MultipartFile.fromFile(preparedFile.path, filename: fileName),
    });
    final res = await _apiClient.postMultipart(path, formData: formData)
        .whenComplete(() => ImageUploadHelper.discardPrepared(source: file, prepared: preparedFile));
    if (res is Map && res['data'] is Map && res['data']['token'] != null) {
      return res['data']['token'].toString();
    }
    throw const AppException('Phản hồi tải ảnh không hợp lệ từ máy chủ.', 502);
  }

  /// Đồng bộ phiếu biểu mẫu thị trường (survey / collect) lên server
  Future<void> _syncSubmitForm(SyncQueueEntry entry) async {
    final payload = jsonDecode(entry.payload) as Map<String, dynamic>;
    payload['is_offline_sync'] = true;
    payload['client_uuid'] = entry.clientUuid;

    // Nếu phiếu gắn với một lượt viếng thăm offline, giải quyết visit_id từ parent
    SyncQueueEntry? visitParent;
    if (payload['visit_id'] != null) {
      final vId = int.tryParse(payload['visit_id'].toString()) ?? 0;
      if (vId <= 0 && entry.parentUuid != null) {
        final parent = await _db.getEntryByClientUuid(entry.parentUuid!);
        if (parent != null && parent.serverId != null && parent.serverId! > 0) {
          payload['visit_id'] = parent.serverId;
          visitParent = parent;
        } else {
          _throwParentUnresolved(entry, parent, 'Chưa có serverId của lượt viếng thăm cha cho biểu mẫu');
        }
      }
    }

    // Phiếu khảo sát của lượt ở điểm bán TẠO NGOẠI TUYẾN: màn điền khoá ô điểm bán bằng id trong máy (0 — chưa có id server)
    // ⇒ server 422 ô điểm bán. Đổi sang id server của điểm bán qua `customer_client_uuid` của lượt cha (rà soát 24/11/2026).
    if (payload['visit_id'] != null && entry.parentUuid != null) {
      visitParent ??= await _db.getEntryByClientUuid(entry.parentUuid!);
      if (visitParent != null) await _resolveOfflineOutletInAnswers(payload, visitParent);
    }

    // §9.1: client_boot_id cho phiếu offline; queued_seconds tính NGAY TRƯỚC mỗi lệnh gửi ([stampQueuedSeconds]) — tải ảnh
    // có thể mất vài phút, số tính từ trước là lùi giờ nộp đúng bằng thời gian tải (rà soát 24/11/2026).
    payload['client_boot_id'] = entry.bootId;
    void stampQueuedSeconds(Map<String, dynamic> body) {
      final queuedSec = SystemClock.calculateQueuedSeconds(
        createdElapsedMs: entry.createdElapsed,
        entryBootId: entry.bootId,
        wallFallbackCreatedAtMs: _tapWallMs(payload, entry), // máy khởi động lại ⇒ theo giờ máy, như check-in (#25195)
      );
      if (queuedSec != null) body['queued_seconds'] = queuedSec;
    }

    // §5: Trích xuất _local_photo_paths phục vụ tải ảnh lên hoặc tải lại khi bị dọn rác
    final localPhotoPaths = payload['_local_photo_paths'] as Map<String, dynamic>?;
    final answers = payload['answers'] is Map<String, dynamic>
        ? Map<String, dynamic>.from(payload['answers'] as Map)
        : <String, dynamic>{};

    // Ảnh nháp chỉ còn token: token → tệp gốc ([FormsRepositoryImpl] chép vào hàng đợi) — chỉ dùng khi token đã bị dọn.
    final tokenFiles = payload['_token_files'] is Map ? payload['_token_files'] as Map : const {};

    Future<void> uploadAllLocalPhotos({bool replaceTokens = false}) async {
      if (localPhotoPaths == null || localPhotoPaths.isEmpty) return;
      for (final kv in localPhotoPaths.entries) {
        final fieldCode = kv.key;
        final paths = kv.value;
        // Ảnh của ô đang ẩn / loại không chụp ảnh: không tải, không dựng lại ô (#24698 vòng 4, F1).
        if (!hasPhotoSlot(answers, fieldCode)) continue;
        if (paths is List) {
          final newTokens = <String>[];
          for (final p in paths) {
            // Ảnh đã có token (bản nháp khôi phục): giữ nguyên — trừ khi server báo token đã bị dọn và còn tệp gốc.
            if (isUploadedPhotoToken(p.toString())) {
              final src = replaceTokens ? tokenFiles[p.toString()]?.toString() : null;
              final f = src == null ? null : await OfflinePhotoStore.existingFile(src);
              newTokens.add(f == null ? p.toString() : await _uploadTempPhoto('/dms/form-photos', f));
              continue;
            }
            final file = await OfflinePhotoStore.existingFile(p.toString());
            // Mất tệp ⇒ báo lỗi (dead), không nộp phiếu thiếu ảnh mà không ai biết.
            if (file == null) {
              throw const AppException('Ảnh của phiếu không còn trên máy, không gửi được.', 410);
            }
            newTokens.add(await _uploadTempPhoto('/dms/form-photos', file));
          }
          if (newTokens.isNotEmpty) {
            // Khoá ma trận `<ô>::<loại>` ⇒ ghi vào `photos.<loại>` của ô (#24767).
            applyPhotoList(answers, fieldCode, newTokens);
          }
        }
      }
      payload['answers'] = answers;
      // Ghi token vào dòng hàng đợi NGAY: POST sau đó hỏng tạm (5xx / quá giờ) thì lần thử sau không tải lại toàn bộ ảnh
      // (tốn 3G, mỗi lần để lại một bộ ảnh mồ côi trên server). `_local_photo_paths` giữ nguyên ⇒ server báo token đã bị
      // dọn vẫn tải lại được từ tệp gốc (rà soát 05/12/2026). Đọc lại dòng hiện tại để không đè khoá khác (bộ đếm lỗi…).
      final current = (await _db.getEntryById(entry.id))?.payload ?? entry.payload;
      final stored = jsonDecode(current) as Map<String, dynamic>;
      stored['answers'] = answers;
      await _db.updatePayload(entry.id, jsonEncode(stored));
    }

    // Chỉ tải khi một Ô ẢNH (khoá của `_local_photo_paths`) còn giữ chuỗi chưa là token — đoán trên MỌI ô danh sách (ô chọn
    // nhiều cũng là danh sách chuỗi) là phiếu nào có ô chọn nhiều cũng tải lại toàn bộ ảnh mỗi lần thử (rà soát 24/11/2026).
    if (localPhotoPaths != null && formAnswersNeedPhotoUpload(answers, localPhotoPaths.keys)) {
      await uploadAllLocalPhotos();
    }

    // Payload gửi lên server loại bỏ các khoá nội bộ
    // Bộ đếm lỗi của hàng đợi ([recordQueueServerFailure], [recordStuckFailure]) cũng là khoá nội bộ.
    final sendPayload = withoutQueueChainKeys(payload);
    sendPayload.remove('_local_photo_paths');
    sendPayload.remove('_token_files');
    sendPayload.remove('_outlet_codes');

    dynamic response;
    try {
      stampQueuedSeconds(sendPayload);
      response = await _apiClient.post(
        '/dms/form-submissions',
        data: OutletContract.toWire(sendPayload),
      );
    } catch (e) {
      final errStr = e.toString().toLowerCase();
      // §5 & §6: Nếu server báo "không tìm thấy ảnh vừa tải lên. Vui lòng tải lại."
      // do cron dọn rác sau 1 ngày, app tự động tải lại ảnh gốc từ máy và nộp lại với CÙNG client_uuid
      if ((errStr.contains('không tìm thấy ảnh') || errStr.contains('không tìm thấy ảnh vừa tải lên')) &&
          localPhotoPaths != null &&
          localPhotoPaths.isNotEmpty) {
        debugPrint('[SyncService] Phát hiện ảnh bị dọn rác, tự động tải lại ảnh gốc từ máy...');
        await uploadAllLocalPhotos(replaceTokens: true);
        sendPayload['answers'] = payload['answers'];
        stampQueuedSeconds(sendPayload);
        // Gửi lại cùng client_uuid (§3 & §5)
        response = await _apiClient.post(
          '/dms/form-submissions',
          data: OutletContract.toWire(sendPayload),
        );
      } else {
        rethrow;
      }
    }

    int? serverId;
    bool isDuplicate = false;
    if (response is Map<String, dynamic>) {
      final data = response['data'];
      if (data is Map<String, dynamic>) {
        if (data['id'] is num) {
          serverId = (data['id'] as num).toInt();
        }
        isDuplicate = data['duplicate'] == true;
      }
    }

    // §3 & §9: duplicate: true coi như thành công, xoá khỏi hàng đợi
    await _db.markDone(entry.id, serverId: serverId);
    debugPrint('[SyncService] Đồng bộ phiếu biểu mẫu thành công! UUID: ${entry.clientUuid}, Server ID: $serverId, Duplicate: $isDuplicate');
  }

  /// Phiếu khảo sát mang id điểm bán TRONG MÁY (≤ 0: điểm bán tạo ngoại tuyến) ⇒ đổi `customer_id` và các ô điểm bán trong
  /// `answers` mang ĐÚNG id đó sang id server, tra qua `customer_client_uuid` của dòng tạo lượt [visitParent] (dòng tạo điểm
  /// bán trong hàng đợi, hoặc điểm bán trong máy đã có id). Không tra được ⇒ giữ nguyên (server báo lỗi như trước).
  Future<void> _resolveOfflineOutletInAnswers(Map<String, dynamic> payload, SyncQueueEntry visitParent) async {
    final localId = int.tryParse(payload['customer_id']?.toString() ?? '');
    if (localId == null || localId > 0) return;
    String? customerUuid;
    try {
      customerUuid = (jsonDecode(visitParent.payload) as Map)['customer_client_uuid']?.toString();
    } catch (_) {}
    if (customerUuid == null || customerUuid.isEmpty) return;
    int? serverId;
    final createEntry = await _db.getEntryByClientUuid(customerUuid);
    if (createEntry != null && (createEntry.serverId ?? 0) > 0) {
      serverId = createEntry.serverId;
    } else {
      final localCust = await (_db.select(_db.localCustomers)
            ..where((tbl) => tbl.clientUuid.equals(customerUuid!))
            ..limit(1))
          .getSingleOrNull();
      if ((localCust?.id ?? 0) > 0) serverId = localCust!.id;
    }
    if (serverId == null) return;
    payload['customer_id'] = serverId;
    final answers = payload['answers'];
    final codes = payload['_outlet_codes'];
    if (answers is Map) {
      payload['answers'] = replaceOfflineOutletInAnswers(Map<String, dynamic>.from(answers), localId, serverId,
          outletCodes: codes is List ? codes.map((e) => '$e') : const []);
    }
  }

  /// Đồng bộ bản ghi khai báo vị trí lên máy chủ (§4 & §5)
  Future<void> _syncPositionDeclaration(SyncQueueEntry entry) async {
    final rawSource = jsonDecode(entry.payload) as Map<String, dynamic>;

    // 1. Phân giải & upload các ảnh cục bộ
    final resolvedTokens = <String>[];
    final existingTokens = rawSource['photo_tokens'];
    if (existingTokens is List) {
      for (final t in existingTokens) {
        final str = t.toString().trim();
        if (str.length == 32 && !str.contains('/') && !str.contains(r'\')) {
          resolvedTokens.add(str);
        }
      }
    }

    final localPaths = rawSource['local_photo_paths'];
    final savedTokens = rawSource[declarationUploadedTokensKey];
    final uploaded = <String, dynamic>{if (savedTokens is Map) ...Map<String, dynamic>.from(savedTokens)};
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (localPaths is List) {
      for (final p in localPaths) {
        final path = p.toString().trim();
        if (path.isNotEmpty) {
          // Dựng lại theo thư mục Documents hiện tại (iOS đổi UUID thư mục app sau cập nhật) — cùng luật ảnh khác.
          final file = await OfflinePhotoStore.existingFile(path);
          // Mất tệp ⇒ báo lỗi (dead), không gửi khai báo thiếu ảnh mà không ai biết — cùng luật ảnh phiếu/viếng thăm.
          if (file == null) {
            throw const AppException('Ảnh khai báo vị trí không còn trên máy, không gửi được.', 410);
          }
          final saved = uploaded[path];
          final savedAt = saved is Map ? (saved['at'] as num?)?.toInt() ?? 0 : 0;
          final String token;
          if (saved is Map && nowMs - savedAt < customerUploadedTokenReuseWindow.inMilliseconds) {
            token = saved['token'].toString();
          } else {
            token = await _uploadTempPhoto('/dms/position-photos', file);
            uploaded[path] = {'token': token, 'at': nowMs};
            // Ghi NGAY: khai báo chờ lượt trước đóng được thử lại nhiều lần, không tải lại ảnh mỗi lần.
            final stored = jsonDecode((await _db.getEntryById(entry.id))?.payload ?? entry.payload) as Map<String, dynamic>;
            stored[declarationUploadedTokensKey] = uploaded;
            await _db.updatePayload(entry.id, jsonEncode(stored));
          }
          if (!resolvedTokens.contains(token)) {
            resolvedTokens.add(token);
          }
        }
      }
    }

    // 2. Tính toán queued_seconds (§5.1) dùng đồng hồ đơn điệu
    final queuedSeconds = SystemClock.calculateQueuedSeconds(
      createdElapsedMs: entry.createdElapsed,
      entryBootId: entry.bootId,
    );

    // 3. Gửi lên POST /dms/position-declarations
    final payloadMap = <String, dynamic>{
      'reason_id': rawSource['reason_id'],
      'lat': rawSource['lat'],
      'lng': rawSource['lng'],
      'photo_tokens': resolvedTokens,
      'is_offline_sync': true,
      'client_uuid': entry.clientUuid,
      'client_boot_id': entry.bootId,
    };

    if (queuedSeconds != null) {
      payloadMap['queued_seconds'] = queuedSeconds;
    }
    if (rawSource['outlet_id'] != null) {
      payloadMap['outlet_id'] = rawSource['outlet_id'];
    }
    if (rawSource['accuracy_m'] != null) {
      payloadMap['accuracy_m'] = rawSource['accuracy_m'];
    }
    if (rawSource['title'] != null && rawSource['title'].toString().trim().isNotEmpty) {
      payloadMap['title'] = rawSource['title'].toString().trim();
    }
    if (rawSource['address'] != null && rawSource['address'].toString().trim().isNotEmpty) {
      payloadMap['address'] = rawSource['address'].toString().trim();
    }
    if (rawSource['note'] != null && rawSource['note'].toString().trim().isNotEmpty) {
      payloadMap['note'] = rawSource['note'].toString().trim();
    }
    if (rawSource['is_mock_location'] != null) {
      payloadMap['is_mock_location'] = rawSource['is_mock_location'];
    }
    if (rawSource['client_time'] != null && rawSource['client_time'].toString().isNotEmpty) {
      payloadMap['client_time'] = rawSource['client_time'];
    }
    if (rawSource['device_info'] != null) {
      payloadMap['device_info'] = rawSource['device_info'];
    }

    final response = await _apiClient.post(
      '/dms/position-declarations',
      data: payloadMap,
    );

    int? serverId;
    String? declaredAt;
    String? declaredDate;

    if (response is Map<String, dynamic>) {
      final data = response['data'] is Map<String, dynamic>
          ? response['data'] as Map<String, dynamic>
          : response;
      if (data['id'] != null) {
        serverId = int.tryParse(data['id'].toString());
      }
      declaredAt = data['declared_at']?.toString();
      declaredDate = data['declared_date']?.toString();
    }

    await _db.markDone(entry.id, serverId: serverId);
    debugPrint('[SyncService] Đồng bộ khai báo vị trí thành công! UUID: ${entry.clientUuid}, Server ID: $serverId, mốc: $declaredAt');

    // Cập nhật trạng thái 'synced' trong danh sách lịch sử cục bộ
    try {
      await _ref.read(positionDeclarationRepositoryProvider).updateLocalDeclarationStatus(
        entry.clientUuid,
        syncStatus: 'synced',
        serverId: serverId,
        declaredAt: declaredAt,
        declaredDate: declaredDate,
      );
    } catch (_) {}
  }

  /// Đồng bộ lượt chấm công lên máy chủ (§3 API-CHAM-CONG-MOBILE-2026-10-05.md)
  Future<void> _syncAttendancePunch(SyncQueueEntry entry) async {
    final payload = jsonDecode(entry.payload) as Map<String, dynamic>;
    // Giờ công = giờ server lúc nhận − khoảng nằm chờ (#24618, chủ hệ thống chốt 02/11/2026): gửi khoảng chờ đo bằng
    // đồng hồ máy (cùng cách check-in). Máy đã khởi động lại ⇒ null ⇒ KHÔNG gửi (server ghi giờ nhận, không đoán).
    payload['is_offline_sync'] = '1';
    final queuedSec = SystemClock.calculateQueuedSeconds(
      createdElapsedMs: entry.createdElapsed,
      entryBootId: entry.bootId,
    );
    if (queuedSec != null) {
      payload['queued_seconds'] = queuedSec;
    }
    final res = await _apiClient.post(
      '/attendance/mobile/punch',
      data: payload,
    );

    int? serverId;
    if (res is Map<String, dynamic>) {
      final data = res['data'] is Map<String, dynamic>
          ? res['data'] as Map<String, dynamic>
          : res;
      if (data['id'] != null) {
        serverId = int.tryParse(data['id'].toString());
      }
    }
    // 2xx KHÔNG có mã ⇒ chưa xong: ảnh chấm công chờ mã lượt (#24401, #25875).
    if (serverId == null || serverId <= 0) throw _missingServerIdError('lượt chấm công');
    await _db.markDone(entry.id, serverId: serverId);
    debugPrint('[SyncService] Đồng bộ lượt chấm công thành công! UUID: ${entry.clientUuid}, Server ID: $serverId');
  }

  /// Đồng bộ ảnh của lượt chấm công lên máy chủ (§4 API-CHAM-CONG-MOBILE-2026-10-05.md)
  Future<void> _syncAttendancePhoto(SyncQueueEntry entry) async {
    final payload = jsonDecode(entry.payload) as Map<String, dynamic>;
    int? punchId = payload['punch_id'] as int?;

    // Nếu punchId âm (tạo offline), cố gắng tìm serverId của lượt chấm cha qua parentUuid
    SyncQueueEntry? parent;
    if ((punchId == null || punchId <= 0)) {
      if (entry.parentUuid != null) {
        parent = await _db.getEntryByClientUuid(entry.parentUuid!);
        if (parent != null && parent.serverId != null && parent.serverId! > 0) {
          punchId = parent.serverId;
        }
      }
      // Dòng đời cũ không ghi lượt cha: cha = lượt chấm xếp NGAY TRƯỚC ảnh (mọi trạng thái). Lượt đó chưa gửi thì CHỜ,
      // bị từ chối / không có thì báo lỗi — KHÔNG lấy "lượt đã gửi gần nhất": gắn nhầm ảnh sang lượt chấm khác (#24401).
      if ((punchId == null || punchId <= 0) && entry.parentUuid == null) {
        parent = await _db.findPunchEntryBefore(entry);
        if (parent == null) {
          throw const AppException('Không tìm thấy lượt chấm công của ảnh này trên máy, không gửi được.', 410);
        }
        if ((parent.serverId ?? 0) > 0) punchId = parent.serverId;
      }
    }

    if (punchId == null || punchId <= 0) {
      debugPrint('[SyncService] Chưa tìm thấy serverId của lượt chấm cho ảnh, giữ lại để retry sau');
      _throwParentUnresolved(entry, parent, 'Lượt chấm công chưa được đồng bộ lên máy chủ',
          parentUuid: entry.parentUuid ?? parent?.clientUuid);
    }

    final file = await OfflinePhotoStore.existingFile(entry.localPath ?? payload['local_path']?.toString());
    if (file == null) {
      throw const AppException('Tệp ảnh chấm công không còn trên máy, không gửi được.', 410);
    }

    final preparedFile = await ImageUploadHelper.prepareImageForUpload(file);
    final fileName = ImageUploadHelper.getValidFileName(preparedFile.path);

    final formMap = <String, dynamic>{
      'file': await MultipartFile.fromFile(preparedFile.path, filename: fileName),
      'photo_type': payload['photo_type'] ?? 'front',
    };
    if (payload['taken_at'] != null) formMap['taken_at'] = payload['taken_at'];
    if (payload['lat'] != null) formMap['lat'] = payload['lat'];
    if (payload['lng'] != null) formMap['lng'] = payload['lng'];

    final formData = FormData.fromMap(formMap);
    await _apiClient.postMultipart('/attendance/mobile/punches/$punchId/photos', formData: formData)
        .whenComplete(() => ImageUploadHelper.discardPrepared(source: file, prepared: preparedFile));
    await _db.markDone(entry.id);
    debugPrint('[SyncService] Đồng bộ ảnh chấm công thành công cho lượt #$punchId!');
  }



  String _extractDioErrorMessage(DioException dioErr) {
    final data = dioErr.response?.data;
    if (data is Map) {
      if (data['message'] != null && data['message'].toString().trim().isNotEmpty) {
        return data['message'].toString().trim();
      }
      if (data['error'] != null && data['error'].toString().trim().isNotEmpty) {
        return data['error'].toString().trim();
      }
    } else if (data is String && data.trim().isNotEmpty) {
      return data.trim();
    }
    return dioErr.message ?? 'Lỗi không xác định từ máy chủ';
  }

  /// Xử lý lỗi từ Dio theo phân loại của đặc tả (§8.2 & §9)
  Future<_SyncItemStatus> _handleDioError(
    SyncQueueEntry entry,
    DioException dioErr,
    List<SyncDeadError> currentDeadErrors,
  ) async {
    final statusCode = dioErr.response?.statusCode;
    final errorMsg = _extractDioErrorMessage(dioErr);
    final data = dioErr.response?.data;
    return await _handleErrorByStatus(entry, statusCode, errorMsg, currentDeadErrors,
        networkError: dioErr.response == null && _isDioNetworkError(dioErr),
        errorCode: data is Map ? data['code']?.toString() : nonApiErrorCode(statusCode, data),
        errorData: data is Map && data['data'] is Map ? Map<String, dynamic>.from(data['data'] as Map) : null);
  }

  /// Xử lý lỗi từ AppException
  Future<_SyncItemStatus> _handleAppException(
    SyncQueueEntry entry,
    AppException appErr,
    List<SyncDeadError> currentDeadErrors,
  ) async {
    return await _handleErrorByStatus(entry, appErr.statusCode, appErr.message, currentDeadErrors,
        parentPending: appErr is _ParentPendingException,
        networkError: appErr is NetworkException,
        errorCode: appErr.code,
        errorData: appErr.data);
  }

  /// DioException KHÔNG qua ApiClient (không có phản hồi) là lỗi MẠNG: quá giờ, không kết nối được, đứt socket.
  static bool _isDioNetworkError(DioException e) =>
      const {
        DioExceptionType.connectionTimeout,
        DioExceptionType.sendTimeout,
        DioExceptionType.receiveTimeout,
        DioExceptionType.connectionError,
      }.contains(e.type) ||
      e.error is SocketException ||
      e.error is HttpException;

  /// Xử lý lỗi chung (ngoại lệ mạng hoặc không xác định)
  Future<_SyncItemStatus> _handleGenericError(SyncQueueEntry entry, Object error) async {
    return await _handleErrorByStatus(entry, null, error.toString(), [],
        networkError: error is SocketException || error is HttpException || error is TimeoutException);
  }

  /// Xử lý lỗi tập trung theo status code:
  /// - 401 / DMS_APP_FORBIDDEN: lỗi của PHIÊN đăng nhập -> giữ pending, dừng lô ([_SyncItemStatus.authBlocked])
  /// - 4xx khác (trừ 408/429): Lỗi hỏng vĩnh viễn -> KHÔNG RETRY, chuyển 'dead', báo cho người dùng
  /// - 408 / 429 / 5xx / Network (statusCode == null): Lỗi tạm thời -> RETRY với Exponential Backoff
  Future<_SyncItemStatus> _handleErrorByStatus(
    SyncQueueEntry entry,
    int? statusCode,
    String errorMsg,
    List<SyncDeadError> currentDeadErrors, {
    bool parentPending = false,
    bool networkError = false,
    String? errorCode,
    Map<String, dynamic>? errorData,
  }) async {
    // 0. Phiên hết hạn / tài khoản bị thu quyền app: dữ liệu của mục KHÔNG sai — đăng nhập lại là gửi được. Chuyển
    // dead ở đây (bản cũ) là mất trắng: mục dead chỉ xoá được, và cả lô phía sau cũng nhận đúng lỗi này.
    // Buộc đổi mật khẩu (#25831) cũng là lỗi của phiên: giữ chờ, đổi xong là gửi được — KHÔNG đăng xuất cưỡng bức (phiên
    // còn sống, `sessionCleared()` = false).
    if (statusCode == 401 || errorCode == 'DMS_APP_FORBIDDEN' || errorCode == passwordChangeRequiredCode) {
      _lastAuthBlockForbidden = errorCode == 'DMS_APP_FORBIDDEN';
      await _db.reschedule(
        entry.id,
        nextAttemptAt: DateTime.now().millisecondsSinceEpoch + authBlockedRetryDelay.inMilliseconds,
        attempts: entry.attempts,
        error: errorMsg,
      );
      return _SyncItemStatus.authBlocked;
    }

    // 1. §9: Nếu nhận 422 "đã check-out rồi" hoặc "đã đóng" -> Coi là THÀNH CÔNG để dọn hàng đợi
    // CHỈ cho check-out / huỷ lượt (đóng lượt hai lần là cùng kết quả). Mục khác (điểm bán, phiếu, ảnh…) mà câu
    // lỗi lỡ chứa cụm này ("Tuyến đã đóng", nhãn tự do…) thì bị nuốt thành "đã gửi" — mất dữ liệu không báo.
    // Lệnh huỷ KHÔNG đi luật này: [_syncCancelVisit] tự phân loại 422 ([_cancelRefusalOf]) và ghi trạng thái lượt — coi là
    // xong ở đây là bỏ qua bước đó (#25195).
    if (statusCode == 422 &&
        entry.entity == 'visit' &&
        entry.op == 'checkout' &&
        (errorMsg.contains('đã check-out rồi') || errorMsg.contains('đã đóng'))) {
      debugPrint('[SyncService] Mục #${entry.id} nhận 422 (đã check-out rồi) -> Coi là thành công (§9).');
      await _db.markDone(entry.id);
      return _SyncItemStatus.success;
    }

    // 2. Ca đặc biệt: Server trả 409 hoặc đã tồn tại (ALREADY_EXISTS) (§4.3)
    // Coi là THÀNH CÔNG để đảm bảo idempotency — TRỪ dòng tạo mà mục con cần mã server ([_isParentCreate]): 409 không mang
    // mã ⇒ đánh dấu xong là mục con chờ mã mãi (#24401). Server khử trùng theo client_uuid (gửi lại ⇒ 200 kèm bản ghi cũ;
    // máy chủ hiện không trả 409 cho các lệnh tạo này) ⇒ thử lại để lấy mã, KHÔNG trần (dòng tạo cha không bị cho chết).
    if (statusCode == 409 && !_isParentCreate(entry)) {
      debugPrint('[SyncService] Mục #${entry.id} đã tồn tại trên server (409 ALREADY_EXISTS), đánh dấu done.');
      await _db.markDone(entry.id);
      return _SyncItemStatus.success;
    }

    // 3. Phân loại lỗi 4xx (400 <= statusCode < 500):
    // -> LỖI HỎNG VĨNH VIỄN (Permanent Client Error)
    // -> KHÔNG RETRY, chuyển sang 'dead', báo cho người dùng biết
    // Ảnh / phiếu của lượt ghi chuỗi lỗi (chỉ để thôi giữ check-out — [releasesCheckout]), không bỏ cuộc. Lần gửi hỏng
    // KHÔNG do mạng đều đếm (5xx, trả sai, trang không phải API, lỗi nén ảnh/tệp…) — "đang chờ lượt cha" không đếm. Lỗi
    // MẠNG ([networkError]: quá giờ, mất kết nối) cắt chuỗi: ảnh lớn trên sóng yếu quá giờ nhiều
    // lần là chưa gửi được, không phải hỏng — đếm vào thì check-out được thả TRƯỚC ảnh/phiếu, server 422 thiếu ảnh/phiếu
    // bắt buộc ⇒ check-out chết hẳn (rà soát 24/11/2026).
    var giveUp = false;
    if (AppDatabase.checkoutGatedEntities.contains(entry.entity) &&
        !parentPending &&
        // Trang không phải của API (413 / 400 của proxy…) lặp lại cũng tính như 5xx ⇒ có trần, không giữ check-out mãi.
        (statusCode == null || statusCode >= 500 || errorCode == nonApiResponseCode)) {
      // Đọc lại dòng: lượt gửi có thể đã ghi token ảnh vào payload (tải xong, POST hỏng) — đè bằng bản đầu lượt là mất.
      final current = (await _db.getEntryById(entry.id))?.payload ?? entry.payload;
      final (payload, _) = recordQueueServerFailure(
        current,
        serverError: !networkError,
        nowMs: DateTime.now().millisecondsSinceEpoch,
      );
      if (payload != current) await _db.updatePayload(entry.id, payload);
    }

    // Lỗi lặp lại TẤT ĐỊNH mà vẫn coi là tạm (#25874): trang không phải API (WAF / proxy / Wi-Fi đòi đăng nhập, kể cả trang
    // trả 200). Lỗi MẠNG không đếm: không phân biệt được proxy cắt thân lớn với sóng yếu — đếm thì ảnh trên sóng yếu bị cho
    // chết, check-out đi trước thiếu ảnh. Có trần để mục không thử lại mãi — tới trần thì dead kèm câu rõ.
    // CHỈ loại mục chết rồi còn "Gửi lại" được ([AppDatabase.canRetryKind]) và KHÔNG phải dòng tạo cha ([_isParentCreate]):
    // check-in, chấm công, khai báo, lệnh sửa chết là chỉ còn xoá — mất bản ghi thật (check-in chết kéo theo ảnh/phiếu/
    // check-out của lượt); dòng tạo điểm bán có thể ĐÃ lên server (quá giờ giữa chừng, 200 thiếu mã) — cho chết thì sửa / xoá
    // điểm bán trong máy hiểu nhầm "server từ chối". Chúng tiếp tục thử lại; điều kiện gây lỗi (Wi-Fi đòi đăng nhập, proxy)
    // thường hết khi đổi mạng. Ảnh / phiếu của lượt chết ở trần thì thôi giữ check-out (server có thể từ chối check-out
    // thiếu ảnh — đóng lại lượt từ tuyến; ảnh "Gửi lại" được): vẫn hơn kẹt vĩnh viễn chặn cả đăng xuất.
    final parentCreate409 = statusCode == 409 && _isParentCreate(entry);
    if (!giveUp &&
        AppDatabase.canRetryKind(entry) &&
        !_isParentCreate(entry) &&
        errorCode == nonApiResponseCode) {
      final current = (await _db.getEntryById(entry.id))?.payload ?? entry.payload;
      final (payload, stop) = recordStuckFailure(current, nowMs: DateTime.now().millisecondsSinceEpoch);
      if (payload != current) await _db.updatePayload(entry.id, payload);
      if (stop) {
        giveUp = true;
        errorMsg = 'Gửi không thành công $stuckMaxFailures lần trong hơn ${stuckGiveUpAfter.inHours} giờ — đã '
            'dừng tự gửi. Kiểm tra mạng (Wi-Fi có đòi đăng nhập không) rồi gửi lại, hoặc báo quản trị: $errorMsg';
      }
    }

    // 408 (quá giờ) / 429 (quá tải — proxy/LB trả) là lỗi TẠM, cùng luật đường trực tuyến (CustomerRepositoryImpl).
    // Check-in bị từ chối vì còn lượt trước chưa check-out (DMS_VISIT_STILL_OPEN): CHỜ — lượt trước được check-out /
    // huỷ là gửi được; coi là lỗi vĩnh viễn thì lượt mới (cùng ảnh, phiếu, check-out của nó) bị bỏ trắng.
    // Khai báo vị trí chịu cùng luật (28/12/2026).
    var stillOpen = errorCode == openVisitErrorCode && AppDatabase.needsVisitsClosed(entry);
    if (stillOpen) {
      Map<String, dynamic> p = {};
      try {
        // Đọc lại dòng: lượt gửi vừa rồi có thể đã ghi token ảnh vào payload.
        p = jsonDecode((await _db.getEntryById(entry.id))?.payload ?? entry.payload) as Map<String, dynamic>;
      } catch (_) {}
      // Server từ 15/11/2026 gửi kèm ĐÚNG lượt đang chặn (#25390) ⇒ lưu vào payload: hàng đợi và cổng chặn xoá lệnh đóng
      // ([AppDatabase.isHoldingLaterVisit]) cùng xét theo lượt đó; server cũ ⇒ đoán theo lệnh đóng bị từ chối.
      // Phản hồi không còn mã ⇒ bỏ mã cũ: đừng chờ theo lượt đã thôi chặn.
      final blocker = openVisitRefOf(errorData);
      if (blocker != null) {
        p[openVisitBlockerKey] = {'open_visit_id': blocker.$1, 'open_visit_client_uuid': blocker.$2};
      } else {
        p.remove(openVisitBlockerKey);
      }
      // Lượt chặn có check-out / huỷ bị từ chối hẳn ⇒ chờ nhân viên đóng lại nó (hoặc cron đầu ngày), KHÔNG đếm vào trần.
      // [entry] còn mang payload CŨ (mã đã bỏ ở trên) ⇒ không có mã thì đoán thẳng, đừng để nó đọc lại mã cũ.
      final waitsForClose = blocker != null
          ? await _db.isCreateWaitingOnClose(entry, blocker: blocker)
          : await _db.hasDeadVisitCloseBefore(entry);
      var count = (p[openVisitCountKey] as num?)?.toInt() ?? 0;
      if (!waitsForClose) p[openVisitCountKey] = ++count;
      await _db.updatePayload(entry.id, jsonEncode(p));
      // Khai báo vị trí KHÔNG chết vì còn lượt mở: người dùng không gửi lại được dòng chết, mà lượt treo tự hết chặn khi qua ngày.
      if (!waitsForClose && count >= openVisitMaxAttempts && entry.entity != 'declaration') {
        stillOpen = false;
        final name = blocker == null ? null : (await findOpenVisitByRef(_ref.read(visitRepositoryProvider), blocker))?.customerName;
        errorMsg = (name ?? '').isNotEmpty
            ? 'Lượt tại "$name" vẫn chưa được check-out / huỷ sau $count lần thử — vào lượt đó để đóng nó: $errorMsg'
            : 'Lượt trước vẫn chưa được check-out / huỷ sau $count lần thử — vào lượt đang mở để đóng nó: $errorMsg';
      }
    }
    final permanentClientError = !stillOpen &&
        !parentCreate409 &&
        errorCode != nonApiResponseCode &&
        statusCode != null && statusCode >= 400 && statusCode < 500 && statusCode != 408 && statusCode != 429;
    if (giveUp || permanentClientError) {
      debugPrint('[SyncService] [4xx - LỖI HỎNG VĨNH VIỄN] Mục #${entry.id} ($statusCode): $errorMsg -> Chuyển "dead", KHÔNG RETRY.');
      await _db.markDead(entry.id, errorMsg);

      // Khách hàng -> đánh dấu lỗi đồng bộ (KHÔNG phải "bị từ chối duyệt" — xem markCustomerSyncError)
      // Lệnh SỬA (điểm bán ĐÃ có trên server) bị từ chối: KHÔNG gắn 'error' lên dòng — dòng 'error' có mã server không bao
      // giờ được đối chiếu dọn đi (điểm bán bị gỡ phân công / xoá thành "ma" mãi trên tuyến, #24698 vòng 3). Lỗi vẫn hiện ở
      // danh sách đồng bộ lỗi; lần tải danh sách sau đặt dòng về bản server (hoặc bỏ nếu server không còn trả).
      if (entry.entity == 'customer') {
        if (entry.op != 'update') await _db.markCustomerSyncError(entry.clientUuid, errorMsg);
        // Tải lại danh sách: lệnh sửa bị từ chối ⇒ dòng về bản server (bỏ giá trị bị từ chối, vd toạ độ dùng tính khoảng cách).
        try {
          _ref.read(customerViewModelProvider.notifier).loadCustomers(isRefresh: true);
        } catch (_) {}
      } else if (entry.entity == 'declaration') {
        try {
          await _ref.read(positionDeclarationRepositoryProvider).updateLocalDeclarationStatus(
            entry.clientUuid,
            syncStatus: 'error',
            error: errorMsg,
          );
        } catch (_) {}
      }

      final deadError = SyncDeadError(
        entryId: entry.id,
        entity: entry.entity,
        clientUuid: entry.clientUuid,
        statusCode: statusCode,
        message: errorMsg,
      );
      currentDeadErrors.add(deadError);
      _recentDeadErrors.removeWhere((e) => e.entryId == entry.id);
      _recentDeadErrors.add(deadError);

      return _SyncItemStatus.dead;
    }

    // Chờ lượt / điểm bán cha có mã server: KHÔNG phải một lần gửi hỏng ⇒ không tăng attempts, lùi ngắn cố định
    // ([parentPendingRetryDelay]), không ăn suất của lượt ([_SyncItemStatus.waitingParent]) (#25195).
    if (parentPending) {
      await _db.reschedule(
        entry.id,
        nextAttemptAt: DateTime.now().millisecondsSinceEpoch + parentPendingRetryDelay.inMilliseconds,
        attempts: entry.attempts,
        error: errorMsg,
      );
      return _SyncItemStatus.waitingParent;
    }

    // 4. Phân loại lỗi 408 / 429 / 5xx hoặc Lỗi mạng (statusCode == null):
    // -> LỖI MẠNG / LỖI SERVER TẠM THỜI (Transient / Network Error)
    // -> RETRY: Exponential Backoff kèm Jitter ±20%
    debugPrint('[SyncService] [5xx / MẠNG - LỖI TẠM THỜI] Mục #${entry.id} (Status: $statusCode): $errorMsg -> Sẽ RETRY theo Backoff.');
    await _applyBackoff(entry, errorMsg);
    return _SyncItemStatus.retryable;
  }

  /// Tính toán lịch thử lại theo Exponential Backoff với Jitter ±20% (§8.2)
  Future<void> _applyBackoff(SyncQueueEntry entry, String error) async {
    final nextAttemptCount = entry.attempts + 1;

    // Các mốc: lần 1: +2s, lần 2: +4s, lần 3: +8s, lần 4: +16s, lần 5+: +300s (5 phút trần)
    int baseDelaySeconds;
    if (nextAttemptCount <= 1) {
      baseDelaySeconds = 2;
    } else if (nextAttemptCount == 2) {
      baseDelaySeconds = 4;
    } else if (nextAttemptCount == 3) {
      baseDelaySeconds = 8;
    } else if (nextAttemptCount == 4) {
      baseDelaySeconds = 16;
    } else {
      baseDelaySeconds = 300; // 5 phút tối đa
    }

    // Thêm nhiễu ngẫu nhiên (jitter) ±20% (§8.2)
    final jitterFactor = 0.8 + (_random.nextDouble() * 0.4); // 0.8 -> 1.2
    final delaySeconds = (baseDelaySeconds * jitterFactor).round();
    final nextAttemptAt = DateTime.now().millisecondsSinceEpoch + (delaySeconds * 1000);

    debugPrint('[SyncService] Mục #${entry.id} thử lại lần $nextAttemptCount sau ${delaySeconds}s do lỗi: $error');

    await _db.reschedule(
      entry.id,
      nextAttemptAt: nextAttemptAt,
      attempts: nextAttemptCount,
      error: error,
    );
  }
}
