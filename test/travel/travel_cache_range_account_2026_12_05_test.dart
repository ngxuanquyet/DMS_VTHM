import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/constants/app_constants.dart';
import 'package:vthm_dms/features/travel/data/models/travel_day_model.dart';
import 'package:vthm_dms/features/travel/data/repositories/travel_repository_impl.dart';
import 'package:vthm_dms/features/travel/data/services/travel_api_service.dart';

/// Máy chủ: [online] = true thì trả [days], ngược lại ném lỗi mạng.
class _Api implements TravelApiService {
  bool online = true;
  List<TravelDayModel> days = const [];

  @override
  Future<List<TravelDayModel>> getMyTravel(
      {String? from, String? to, int page = 1, int perPage = 50, String sort = '-work_date'}) async {
    if (!online) throw Exception('offline');
    return days;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

TravelDayModel _day(String date) => TravelDayModel.fromJson({'id': 1, 'user_id': 7, 'work_date': date, 'road_km': 12});

/// #26462 — quãng đường mất mạng hiện số của KHOẢNG NGÀY KHÁC (bộ đệm một khoá chung mọi from/to và mọi tài khoản).
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({AppConstants.keyUserData: jsonEncode({'id': 7})}));

  test('mất mạng: chỉ trả bộ đệm đúng khoảng ngày, khoảng khác báo lỗi', () async {
    final api = _Api()..days = [_day('2026-11-03')];
    final repo = TravelRepositoryImpl(api);
    await repo.getMyTravel(from: '2026-11-01', to: '2026-11-30');

    api.online = false;
    expect((await repo.getMyTravel(from: '2026-11-01', to: '2026-11-30')).single.workDate, '2026-11-03');
    await expectLater(repo.getMyTravel(from: '2026-12-01', to: '2026-12-31'), throwsA(anything),
        reason: 'lỗi cũ: hiện số km tháng 11 cho tháng 12');
  });

  test('máy chủ trả rỗng ⇒ bộ đệm cập nhật rỗng, không giữ bản cũ', () async {
    final api = _Api()..days = [_day('2026-12-01')];
    final repo = TravelRepositoryImpl(api);
    await repo.getMyTravel(from: '2026-12-01', to: '2026-12-31');
    api.days = const [];
    await repo.getMyTravel(from: '2026-12-01', to: '2026-12-31');
    api.online = false;
    expect(await repo.getMyTravel(from: '2026-12-01', to: '2026-12-31'), isEmpty);
  });

  test('bộ đệm tách theo tài khoản', () async {
    final api = _Api()..days = [_day('2026-12-01')];
    final repo = TravelRepositoryImpl(api);
    await repo.getMyTravel(from: '2026-12-01', to: '2026-12-31');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConstants.keyUserData, jsonEncode({'id': 8}));
    api.online = false;
    await expectLater(repo.getMyTravel(from: '2026-12-01', to: '2026-12-31'), throwsA(anything),
        reason: 'người sau không đọc quãng đường của người trước');
  });
}
