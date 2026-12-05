import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/constants/app_constants.dart';
import 'package:vthm_dms/core/errors/app_exceptions.dart';
import 'package:vthm_dms/core/network/api_client.dart';
import 'package:vthm_dms/features/notifications/data/models/notification_model.dart';
import 'package:vthm_dms/features/notifications/data/repositories/notifications_repository_impl.dart';
import 'package:vthm_dms/features/notifications/data/services/notifications_api_service.dart';

/// Máy chủ giả: [online] quyết định lệnh có tới được không; [serverIds] = thông báo máy chủ đang có (chưa đọc).
class _Api extends NotificationsApiService {
  bool online = false;
  List<String> serverIds = const [];
  final reads = <String>[];
  int readAll = 0;
  _Api() : super(_NoClient());

  @override
  Future<NotificationDataModel> getNotifications({int page = 1, int perPage = 20}) async {
    if (!online) throw Exception('offline');
    return NotificationDataModel.fromJson({
      'today': [for (final id in serverIds) {'id': id, 'title': id, 'isRead': false}],
      'earlier': [],
    });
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

/// Máy chủ trả [error] cho mọi lệnh; đếm lệnh POST.
class _ErrClient implements ApiClient {
  final Object error;
  int posts = 0;
  _ErrClient(this.error);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #post) posts++;
    return Future<dynamic>.error(error);
  }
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

  test('«đọc tất cả» lúc mất mạng ⇒ gửi bù ĐÚNG các thông báo đang thấy, không read-all (thông báo mới không bị đánh đọc)',
      () async {
    final api = _Api()
      ..online = true
      ..serverIds = ['s1', 's2'];
    final repo = NotificationsRepositoryImpl(api);
    await repo.getNotifications();
    api.online = false;
    await repo.markAllAsRead();

    api
      ..online = true
      ..serverIds = ['s1', 's2', 's3-moi'];
    await repo.getNotifications();
    expect(api.readAll, 0, reason: 'review: read-all muộn đánh đọc cả s3-moi chưa ai xem');
    expect(api.reads..sort(), ['s1', 's2']);
  });

  test('lần nạp gửi bù: thông báo đang chờ gửi bù hiện ĐÃ ĐỌC ngay (bản máy chủ lấy trước khi gửi bù vẫn ghi chưa đọc)', () async {
    final api = _Api()
      ..online = true
      ..serverIds = ['s1'];
    final repo = NotificationsRepositoryImpl(api);
    await repo.getNotifications();
    api.online = false;
    await repo.markAllAsRead(); // «đọc tất cả» trong máy chỉ đánh thông báo LƯU TRÊN MÁY, không có id máy chủ
    api.online = true;
    final data = await repo.getNotifications();
    expect(data.today.single.isRead, isTrue);
  });

  test('máy chủ từ chối (404 — thông báo chỉ có trên máy) ⇒ KHÔNG ghi lại để gửi bù mãi', () async {
    final client = _ErrClient(const ServerException('Không tìm thấy', 404));
    expect(await NotificationsApiService(client).markAsRead('visit_1733380000000'), isTrue);
    final temp = _ErrClient(const ServerException('Đang đổi bản', 503));
    expect(await NotificationsApiService(temp).markAsRead('12'), isFalse, reason: 'lỗi tạm vẫn gửi bù');
    final session = _ErrClient(const ServerException('Hết phiên', 401));
    expect(await NotificationsApiService(session).markAsRead('12'), isFalse, reason: '401 (phiên hết) vẫn gửi bù');
  });
}
