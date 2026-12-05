import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/constants/app_constants.dart';
import 'package:vthm_dms/core/network/api_client.dart';
import 'package:vthm_dms/features/notifications/data/models/notification_model.dart';
import 'package:vthm_dms/features/notifications/data/repositories/notifications_repository_impl.dart';
import 'package:vthm_dms/features/notifications/data/services/notifications_api_service.dart';

/// Máy chủ giả: [online] quyết định các lệnh đánh dấu đã đọc có tới được không; ghi lại lệnh đã nhận.
class _Api extends NotificationsApiService {
  bool online = false;
  final reads = <String>[];
  int readAll = 0;
  _Api() : super(_NoClient());

  @override
  Future<NotificationDataModel> getNotifications({int page = 1, int perPage = 20}) async {
    if (!online) throw Exception('offline');
    return NotificationDataModel.fromJson(const {'today': [], 'earlier': []});
  }

  @override
  Future<bool> markAsRead(String id) async {
    if (!online) return false;
    reads.add(id);
    return true;
  }

  @override
  Future<bool> markAllAsRead() async {
    if (!online) return false;
    readAll++;
    return true;
  }
}

class _NoClient implements ApiClient {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// #26462 — đánh dấu thông báo đã đọc lúc mất mạng chỉ ghi trong máy, máy chủ vẫn coi là chưa đọc (lệch web / máy khác).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({AppConstants.keyUserData: jsonEncode({'id': 7})}));

  test('đọc lẻ lúc mất mạng ⇒ có mạng lại, lần tải thông báo gửi bù đúng một lần', () async {
    final api = _Api();
    final repo = NotificationsRepositoryImpl(api);
    await repo.markAsRead('n1');
    await repo.markAsRead('n2');
    expect(api.reads, isEmpty);

    api.online = true;
    await repo.getNotifications();
    expect(api.reads, ['n1', 'n2'], reason: 'lỗi cũ: không bao giờ gửi lại');
    await repo.getNotifications();
    expect(api.reads, ['n1', 'n2'], reason: 'đã gửi xong thì không gửi lại');
  });

  test('«đọc tất cả» lúc mất mạng ⇒ gửi bù read-all, không gửi từng cái', () async {
    final api = _Api();
    final repo = NotificationsRepositoryImpl(api);
    await repo.markAsRead('n1');
    await repo.markAllAsRead();
    api.online = true;
    await repo.getNotifications();
    expect(api.readAll, 1);
    expect(api.reads, isEmpty);
  });
}
