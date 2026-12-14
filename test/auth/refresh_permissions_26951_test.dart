// #26951 — quyền chỉ lưu lúc đăng nhập ⇒ mở app với phiên có sẵn thì đọc lại GET /auth/me và ghi vào hồ sơ đã lưu,
// để quyền vừa cấp (tab «Sản phẩm») hiện ra không cần đăng nhập lại. Lỗi / phản hồi lạ ⇒ null, hồ sơ giữ nguyên.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/constants/app_constants.dart';
import 'package:vthm_dms/features/auth/data/repositories/auth_repository_impl.dart';
import 'package:vthm_dms/features/auth/data/services/auth_api_service.dart';

class _Api extends Fake implements AuthApiService {
  _Api(this.response, {this.fail = false});

  final Map<String, dynamic> response;
  final bool fail;

  @override
  Future<Map<String, dynamic>> me() async {
    if (fail) throw Exception('mất mạng');
    return response;
  }
}

Future<Map<String, dynamic>> _saved() async {
  final prefs = await SharedPreferences.getInstance();
  return jsonDecode(prefs.getString(AppConstants.keyUserData)!) as Map<String, dynamic>;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyUserData: jsonEncode({'id': '7', 'username': 'NV1', 'permissions': ['/dms/visit/create']}),
    });
  });

  test('ghi danh sách quyền mới vào hồ sơ đã lưu, giữ các trường khác', () async {
    final repo = AuthRepositoryImpl(_Api({
      'success': true,
      'data': {'permissions': ['/dms/visit/create', '/dms/product-catalog/index']},
    }));
    final perms = await repo.refreshPermissions('7');
    expect(perms, ['/dms/visit/create', '/dms/product-catalog/index']);
    final saved = await _saved();
    expect(saved['permissions'], ['/dms/visit/create', '/dms/product-catalog/index']);
    expect(saved['username'], 'NV1');
  });

  test('lỗi mạng ⇒ null, hồ sơ giữ quyền cũ', () async {
    final repo = AuthRepositoryImpl(_Api(const {}, fail: true));
    expect(await repo.refreshPermissions('7'), isNull);
    expect((await _saved())['permissions'], ['/dms/visit/create']);
  });

  test('phản hồi không thành công / thiếu permissions ⇒ null, hồ sơ giữ nguyên', () async {
    for (final res in [
      {'success': false, 'message': 'x'},
      {'success': true, 'data': {'user': {}}},
      {'success': true, 'data': 'html'},
    ]) {
      expect(await AuthRepositoryImpl(_Api(res)).refreshPermissions('7'), isNull);
    }
    expect((await _saved())['permissions'], ['/dms/visit/create']);
  });

  test('khác tài khoản ⇒ null, KHÔNG ghi (hồ sơ đã lưu của người khác / /auth/me trả người khác)', () async {
    final ok = {
      'success': true,
      'data': {
        'user': {'id': 7},
        'permissions': ['/dms/product-catalog/index'],
      },
    };
    // Hồ sơ trên máy là id 7 nhưng nơi gọi đang làm tươi cho id 8.
    expect(await AuthRepositoryImpl(_Api(ok)).refreshPermissions('8'), isNull);
    // /auth/me trả người id 9 trong khi hồ sơ + nơi gọi là id 7.
    final other = {
      'success': true,
      'data': {
        'user': {'id': 9},
        'permissions': ['/dms/product-catalog/index'],
      },
    };
    expect(await AuthRepositoryImpl(_Api(other)).refreshPermissions('7'), isNull);
    expect((await _saved())['permissions'], ['/dms/visit/create']);
    // Đúng người (id số 7 so với chuỗi '7') ⇒ ghi.
    expect(await AuthRepositoryImpl(_Api(ok)).refreshPermissions('7'), ['/dms/product-catalog/index']);
    expect((await _saved())['permissions'], ['/dms/product-catalog/index']);
  });
}
