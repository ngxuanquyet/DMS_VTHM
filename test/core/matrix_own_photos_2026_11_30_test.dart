import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/dynamic_form/widgets/display_matrix_field_widget.dart';
import 'package:vthm_dms/core/errors/app_exceptions.dart';

/// #26221 (chủ hệ thống chốt 30/11/2026): ô bật `own_skus` ⇒ ẢNH SOS chỉ đòi ở loại có hàng của ta (cùng luật ô mã SKU, cùng
/// luật server). #26220: 403 «không có quyền» của một cửa khác lỗi mạng / thu quyền app.
void main() {
  Map<String, dynamic> matrix({required bool own}) => {
    'matrix': {
      'own_skus': own,
      'brands': [
        {'code': 'vthm', 'name': 'VTHM', 'is_own': true},
        {'code': 'kova', 'name': 'Kova'},
      ],
      'types': [
        {'code': 'ke', 'name': 'Kệ', 'max_photos': 3, 'min_photos': 1},
        {'code': 'tu', 'name': 'Tủ', 'max_photos': 3, 'min_photos': 1},
      ],
    },
  };

  final counts = {
    'vthm': {'ke': 2},
    'kova': {'tu': 4},
  };

  test('bật own_skus: chỉ loại có hàng của ta bị đòi ảnh', () {
    final cfg = DisplayMatrixConfig.fromConfig(matrix(own: true));
    expect(DisplayMatrixFieldWidget.photosError(counts, const {}, cfg), contains('Kệ'));
    expect(
      DisplayMatrixFieldWidget.photosError(counts, {
        'ke': ['a'],
      }, cfg),
      isNull,
      reason: 'Tủ chỉ có hàng đối thủ ⇒ không đòi ảnh.',
    );
  });

  test('tắt own_skus: giữ luật cũ — mọi loại có số > 0 đều đòi ảnh', () {
    final cfg = DisplayMatrixConfig.fromConfig(matrix(own: false));
    expect(
      DisplayMatrixFieldWidget.photosError(counts, {
        'ke': ['a'],
      }, cfg),
      contains('Tủ'),
    );
  });

  test('isPermissionDenied: 403 JSON của một cửa ⇒ true; thu quyền app / HTML proxy / mất mạng ⇒ false', () {
    expect(isPermissionDenied(const ServerException('Bạn không có quyền.', 403, 'FORBIDDEN')), isTrue);
    expect(isPermissionDenied(const DmsAppForbiddenException('x')), isFalse);
    expect(isPermissionDenied(const ServerException('x', 403, nonApiResponseCode)), isFalse);
    expect(isPermissionDenied(const ServerException('x', 500, 'E')), isFalse);
    expect(isPermissionDenied(Exception('mất mạng')), isFalse);
  });
}
