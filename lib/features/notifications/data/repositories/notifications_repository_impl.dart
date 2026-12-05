import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/services/app_notification_service.dart';
import '../../../../core/utils/account_key.dart';
import '../../domain/entities/notification_entity.dart';
import '../../domain/repositories/notifications_repository.dart';
import '../services/notifications_api_service.dart';

class NotificationsRepositoryImpl implements NotificationsRepository {
  final NotificationsApiService _apiService;
  final AppNotificationService _localService;
  NotificationDataEntity? _cachedData;

  NotificationsRepositoryImpl(
    this._apiService, [
    AppNotificationService? localService,
  ]) : _localService = localService ?? AppNotificationService();

  @override
  Future<NotificationDataEntity> getNotifications() async {
    // 1. Đọc danh sách thông báo đã lưu trên máy và danh sách ID đã đọc
    final localData = await _localService.getSavedNotifications();
    // Đã đọc mà máy chủ chưa nhận (gửi bù ngay dưới) — bản máy chủ vừa lấy vẫn ghi chưa đọc, phải tính là đã đọc.
    final readIds = {...await _localService.getReadNotificationIds(), ...await _unsyncedReadIds()};

    // 2. Thử lấy từ server nếu online
    NotificationDataEntity? remoteData;
    try {
      final model = await _apiService.getNotifications();
      remoteData = model.toEntity();
    } catch (_) {}
    // Có mạng lại ⇒ gửi bù các lượt «đã đọc» bấm lúc mất mạng (máy chủ vẫn coi là chưa đọc — lệch với web / máy khác).
    if (remoteData != null) await _flushUnsyncedReads();

    // 3. Kết hợp thông báo local và remote (áp dụng trạng thái đã đọc)
    final combinedToday = <NotificationEntity>[...localData.today];
    final combinedEarlier = <NotificationEntity>[...localData.earlier];

    if (remoteData != null) {
      for (final r in remoteData.today) {
        if (!combinedToday.any((e) => e.id == r.id)) {
          final isRead = r.isRead || readIds.contains(r.id);
          combinedToday.add(r.copyWith(isRead: isRead));
        }
      }
      for (final r in remoteData.earlier) {
        if (!combinedEarlier.any((e) => e.id == r.id)) {
          final isRead = r.isRead || readIds.contains(r.id);
          combinedEarlier.add(r.copyWith(isRead: isRead));
        }
      }
    }

    _cachedData = NotificationDataEntity(
      today: combinedToday,
      earlier: combinedEarlier,
    );
    return _cachedData!;
  }

  /// Khoá lưu các id thông báo đã đọc mà máy chủ chưa nhận, theo tài khoản — đăng xuất GIỮ (đúng người đăng nhập lại thì gửi
  /// bù), người khác không đọc được vì khoá theo tài khoản.
  static const String unsyncedReadsPrefix = 'dms_notif_unsynced_reads';

  Future<List<String>> _unsyncedReadIds() async {
    final prefs = await SharedPreferences.getInstance();
    final account = cacheAccountKey(prefs);
    return account == null ? const [] : (prefs.getStringList('${unsyncedReadsPrefix}_$account') ?? const []);
  }

  Future<void> _rememberUnsynced(Iterable<String> newIds) async {
    final prefs = await SharedPreferences.getInstance();
    final account = cacheAccountKey(prefs);
    if (account == null) return;
    final key = '${unsyncedReadsPrefix}_$account';
    final ids = {...?prefs.getStringList(key), ...newIds};
    await prefs.setStringList(key, ids.toList());
  }

  Future<void> _flushUnsyncedReads() async {
    final prefs = await SharedPreferences.getInstance();
    final account = cacheAccountKey(prefs);
    if (account == null) return;
    final key = '${unsyncedReadsPrefix}_$account';
    final ids = prefs.getStringList(key);
    if (ids == null || ids.isEmpty) return;
    final left = <String>[];
    for (final id in ids) {
      if (!await _apiService.markAsRead(id)) left.add(id);
    }
    if (cacheAccountKey(prefs) != account) return; // đổi người trong lúc gửi
    if (left.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setStringList(key, left);
    }
  }

  @override
  Future<void> markAsRead(String id) async {
    await _localService.markAsRead(id);
    if (!await _apiService.markAsRead(id)) await _rememberUnsynced([id]);
    if (_cachedData != null) {
      _cachedData = NotificationDataEntity(
        today: _cachedData!.today.map((e) => e.id == id ? e.copyWith(isRead: true) : e).toList(),
        earlier: _cachedData!.earlier.map((e) => e.id == id ? e.copyWith(isRead: true) : e).toList(),
      );
    }
  }

  @override
  Future<void> markAllAsRead() async {
    await _localService.markAllAsRead();
    // Chưa tới máy chủ ⇒ gửi bù ĐÚNG các thông báo đang thấy lúc bấm, KHÔNG gửi «đọc tất cả» muộn — thông báo máy chủ phát
    // trong lúc mất mạng (người dùng chưa xem) sẽ bị đánh đã đọc (review #26462).
    if (!await _apiService.markAllAsRead() && _cachedData != null) {
      await _rememberUnsynced(
          [..._cachedData!.today, ..._cachedData!.earlier].where((e) => !e.isRead).map((e) => e.id));
    }
    if (_cachedData != null) {
      _cachedData = NotificationDataEntity(
        today: _cachedData!.today.map((e) => e.copyWith(isRead: true)).toList(),
        earlier: _cachedData!.earlier.map((e) => e.copyWith(isRead: true)).toList(),
      );
    }
  }
}
