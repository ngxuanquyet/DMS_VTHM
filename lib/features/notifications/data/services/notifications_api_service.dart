import '../../../../core/errors/app_exceptions.dart';
import '../../../../core/network/api_client.dart';
import '../models/notification_model.dart';

class NotificationsApiService {
  final ApiClient _apiClient;

  /// Chuông app DMS chỉ hiện tin thị trường (nhắc ca, duyệt/từ chối điểm bán) — server lọc theo `?app=dms`
  /// (22/10/2026). Thiếu tham số thì server trả cả tin việc/phản hồi của One, và "đọc tất cả" đánh dấu cả chúng.
  static const Map<String, dynamic> _appQuery = {'app': 'dms'};

  NotificationsApiService(this._apiClient);

  Future<NotificationDataModel> getNotifications({int page = 1, int perPage = 20}) async {
    final response = await _apiClient.get(
      '/notification/notifications',
      queryParameters: {
        ..._appQuery,
        'page': page,
        'per-page': perPage,
      },
    );
    return NotificationDataModel.fromJson(response as Map<String, dynamic>);
  }

  /// `false` CHỈ khi lỗi tạm (mất mạng, 5xx, 408/429, trang không phải của API) — kho ghi lại để gửi bù (#26462). Máy chủ
  /// trả lời từ chối (4xx: thông báo chỉ có trên máy — id `<loại>_<ms>` —, đã xoá, không phải của mình) ⇒ `true`: gửi lại
  /// vẫn hỏng, giữ lại là gửi bù mãi mỗi lần mở màn.
  Future<bool> markAsRead(String id) =>
      _sentOrRejected(() => _apiClient.post('/notification/notifications/$id/read', queryParameters: _appQuery));

  /// Như [markAsRead].
  Future<bool> markAllAsRead() =>
      _sentOrRejected(() => _apiClient.post('/notification/notifications/read-all', queryParameters: _appQuery));

  Future<bool> _sentOrRejected(Future<dynamic> Function() call) async {
    try {
      await call();
      return true;
    } catch (e) {
      return isPermanentRejection(e);
    }
  }

  Future<int?> getUnreadCount() async {
    try {
      final response = await _apiClient.get('/notification/notifications/unread-count', queryParameters: _appQuery);
      if (response is Map<String, dynamic>) {
        final data = response['data'] ?? response;
        return data['unread'] as int?;
      }
    } catch (_) {}
    return null;
  }
}
