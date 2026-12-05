import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/utils/account_key.dart';
import '../../domain/entities/travel_day_entity.dart';
import '../../domain/entities/travel_leg_entity.dart';
import '../../domain/repositories/travel_repository.dart';
import '../models/travel_day_model.dart';
import '../models/travel_leg_model.dart';
import '../services/travel_api_service.dart';

final travelApiServiceProvider = Provider<TravelApiService>((ref) {
  return TravelApiService(ref.watch(apiClientProvider));
});

final travelRepositoryProvider = Provider<TravelRepository>((ref) {
  return TravelRepositoryImpl(ref.watch(travelApiServiceProvider));
});

class TravelRepositoryImpl implements TravelRepository {
  final TravelApiService _apiService;
  /// Bộ đệm danh sách ngày quãng đường — THEO TÀI KHOẢN, giữ kèm khoảng lọc của lần tải (#26462): bản v1 một khoá chung
  /// mọi khoảng from/to và mọi tài khoản ⇒ mất mạng mở «Tháng này» hiện số km của «Tháng trước», lượt tải của người trước
  /// về muộn ghi đè người sau. Đăng xuất xoá theo tiền tố `dms_travel_`.
  static const String _travelDaysCachePrefix = 'dms_travel_mine_cache_v2';
  static const String _travelLegsCachePrefix = 'dms_travel_legs_cache_v1_';

  TravelRepositoryImpl(this._apiService);

  @override
  Future<List<TravelDayEntity>> getMyTravel({
    String? from,
    String? to,
    int page = 1,
    int perPage = 50,
    String sort = '-work_date',
    bool forceRefresh = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    // Chốt tài khoản TRƯỚC await mạng — đổi người trong lúc chờ thì không ghi kết quả của người cũ.
    final account = cacheAccountKey(prefs);
    final range = '${from ?? ''}|${to ?? ''}|$page|$perPage|$sort';
    try {
      final remoteList = await _apiService.getMyTravel(
        from: from,
        to: to,
        page: page,
        perPage: perPage,
        sort: sort,
      );

      // Lưu cả kết quả RỖNG — không thì bản cũ (của khoảng / lần trước) còn nằm đó.
      if (account != null && cacheAccountKey(prefs) == account) {
        await _saveTravelDaysCache(prefs, account, range, remoteList);
      }

      return remoteList;
    } catch (e) {
      debugPrint('[TravelRepository] Lỗi tải quãng đường từ API: $e. Sử dụng dữ liệu bộ nhớ đệm.');
      // Chỉ trả bộ đệm của ĐÚNG tài khoản + ĐÚNG khoảng lọc — khoảng khác thì báo lỗi, không hiện số của khoảng khác.
      final cached = account == null ? null : _loadTravelDaysCache(prefs, account, range);
      if (cached != null) {
        return cached;
      }
      rethrow;
    }
  }

  @override
  Future<List<TravelLegEntity>> getTravelLegs({
    required dynamic userId,
    required String workDate,
    bool forceRefresh = false,
  }) async {
    final cacheKey = '$_travelLegsCachePrefix${userId}_$workDate';
    try {
      final remoteLegs = await _apiService.getTravelLegs(
        userId: userId,
        workDate: workDate,
      );

      if (remoteLegs.isNotEmpty) {
        _saveTravelLegsCache(cacheKey, remoteLegs);
      }

      return remoteLegs;
    } catch (e) {
      debugPrint('[TravelRepository] Lỗi tải chặng từ API: $e. Sử dụng dữ liệu bộ nhớ đệm.');
      final cached = await _loadTravelLegsCache(cacheKey);
      if (cached.isNotEmpty) {
        return cached;
      }
      rethrow;
    }
  }

  // --- Cache helpers ---

  Future<void> _saveTravelDaysCache(
      SharedPreferences prefs, String account, String range, List<TravelDayModel> days) async {
    try {
      await prefs.setString('${_travelDaysCachePrefix}_$account', jsonEncode({
        'range': range,
        'days': days.map((e) => e.toJson()).toList(),
      }));
    } catch (e) {
      debugPrint('[TravelRepository] Lỗi lưu cache ngày: $e');
    }
  }

  /// Bộ đệm của [account] nếu lưu cho ĐÚNG [range]; ngược lại `null`.
  List<TravelDayEntity>? _loadTravelDaysCache(SharedPreferences prefs, String account, String range) {
    try {
      final raw = prefs.getString('${_travelDaysCachePrefix}_$account');
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map || decoded['range'] != range || decoded['days'] is! List) return null;
      return (decoded['days'] as List)
          .whereType<Map<String, dynamic>>()
          .map((e) => TravelDayModel.fromJson(e))
          .toList();
    } catch (e) {
      debugPrint('[TravelRepository] Lỗi đọc cache ngày: $e');
      return null;
    }
  }

  Future<void> _saveTravelLegsCache(String key, List<TravelLegModel> legs) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonList = legs.map((e) => e.toJson()).toList();
      await prefs.setString(key, jsonEncode(jsonList));
    } catch (e) {
      debugPrint('[TravelRepository] Lỗi lưu cache chặng: $e');
    }
  }

  Future<List<TravelLegEntity>> _loadTravelLegsCache(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          return decoded
              .whereType<Map<String, dynamic>>()
              .map((e) => TravelLegModel.fromJson(e))
              .toList();
        }
      }
    } catch (e) {
      debugPrint('[TravelRepository] Lỗi đọc cache chặng: $e');
    }
    return const [];
  }
}
