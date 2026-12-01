import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/dynamic_form/formula_evaluator.dart';

/// Hàm ngày của ô công thức (#24605) — chép bộ ca của server (`common/tests/Unit/FormulaFieldTest.php`) và web
/// (`vn.vthmgroup.one/src/lib/dynamicFormula.test.ts`) để app ra CÙNG số với `FormulaEvaluator.php`.
void main() {
  num? tinh(String f, [Map<String, dynamic> v = const {}]) => FormulaEvaluator.evaluate(f, (c) => v[c]);

  group('date_diff — số ngày a − b, bỏ phần giờ', () {
    test('ca server/web', () {
      expect(tinh('date_diff(den_ngay, tu_ngay) + 1', {'tu_ngay': '2026-10-15', 'den_ngay': '2026-10-17'}), 3);
      expect(tinh('date_diff(b, a)', {'a': '2026-10-15 22:00:00', 'b': '2026-10-16 01:00:00'}), 1);
    });
    test('âm khi a trước b; dạng giờ app lưu (`yyyy-MM-dd HH:mm`); qua tháng/năm nhuận', () {
      expect(tinh('date_diff(a, b)', {'a': '2026-10-15', 'b': '2026-10-17'}), -2);
      expect(tinh('date_diff(b, a)', {'a': '2026-10-15 23:59', 'b': '2026-10-16 00:00'}), 1);
      expect(tinh('date_diff(b, a)', {'a': '2028-02-28', 'b': '2028-03-01'}), 2);
      expect(tinh('date_diff(b, a)', {'a': '2026-12-31', 'b': '2027-01-01'}), 1);
    });
  });

  group('hour_diff — số giờ a − b tới phút, làm tròn 2 chữ số', () {
    test('ca server/web', () {
      expect(tinh('hour_diff(ket_thuc, bat_dau)', {'bat_dau': '2026-10-16 18:00:00', 'ket_thuc': '2026-10-16 21:30:00'}), 3.5);
      expect(tinh('hour_diff(b, a)', {'a': '2026-10-16 22:00:00', 'b': '2026-10-17 02:15:00'}), 4.25);
      expect(tinh('hour_diff(b, a)', {'a': '2026-10-16', 'b': '2026-10-17'}), 24);
    });
    test('bỏ giây (intdiv timestamp/60) rồi làm tròn 2 chữ số', () {
      // 10 phút ⇒ 0,1666… ⇒ 0,17; giây lẻ không tính (08:00:59 → 08:00).
      expect(tinh('hour_diff(b, a)', {'a': '2026-10-16 08:00:59', 'b': '2026-10-16 08:10:00'}), 0.17);
      expect(tinh('hour_diff(a, b)', {'a': '2026-10-16 08:00', 'b': '2026-10-16 08:10'}), -0.17);
    });
  });

  group('date_add — cộng n ngày, trả `Y-m-d`', () {
    test('kết quả dùng được làm tham số ngày của hàm khác', () {
      expect(tinh('date_diff(date_add(d, 3), d)', {'d': '2026-10-17'}), 3);
      expect(tinh('date_diff(date_add(d, 15), d)', {'d': '2026-12-20 08:30'}), 15); // phần giờ bỏ
      // Số ngày âm lùi qua tháng / năm.
      expect(tinh('date_diff(date_add(d, -1), e)', {'d': '2026-03-01', 'e': '2026-02-28'}), 0);
      expect(tinh('date_diff(date_add(d, -1), e)', {'d': '2027-01-01', 'e': '2026-12-31'}), 0);
      expect(tinh('date_diff(date_add(d, 1), e)', {'d': '2028-02-28', 'e': '2028-02-29'}), 0);
      expect(tinh('date_diff(date_add(d, 2.9), d)', {'d': '2026-03-01'}), 2); // (int) cắt phần lẻ
      expect(tinh('date_diff(date_add(d, 0 - 2.9), d)', {'d': '2026-03-01'}), -2);
    });
    test('kết quả là chuỗi ngày — không phải số ⇒ phép tính/ô công thức đọc là rỗng', () {
      expect(tinh('date_add(d, 3)', {'d': '2026-10-17'}), isNull);
      expect(tinh('date_add(d, 3) + 1', {'d': '2026-10-17'}), isNull);
    });
    test('thiếu số ngày / ngày ⇒ rỗng', () {
      expect(tinh('date_diff(date_add(d), d)', {'d': '2026-10-17'}), isNull);
      expect(tinh('date_diff(date_add(x, 1), d)', {'d': '2026-10-17'}), isNull);
    });
  });

  group('rỗng / sai ⇒ null, không ném lỗi', () {
    test('ca server/web', () {
      expect(tinh('hour_diff(b, a)', {'a': '2026-10-16 08:00:00'}), isNull);
      expect(tinh('date_diff(b, a)'), isNull);
    });
    test('tham số không phải chuỗi ngày (số, chuỗi thường, thiếu tham số)', () {
      expect(tinh('date_diff(b, a)', {'a': 20261015, 'b': '2026-10-17'}), isNull);
      expect(tinh('date_diff(b, a)', {'a': 'hôm qua', 'b': '2026-10-17'}), isNull);
      expect(tinh('date_diff(b)', {'b': '2026-10-17'}), isNull);
      expect(tinh('date_diff()'), isNull);
      expect(tinh('date_diff(b, a)', {'a': '2026-10-15abc', 'b': '2026-10-17'}), isNull);
    });
    test('ô ngày dùng trong phép số học vẫn rỗng (không đọc thành 0)', () {
      expect(tinh('d + 1', {'d': '2026-10-17'}), isNull);
      expect(tinh('max(d, 5)', {'d': '2026-10-17'}), 5); // min/max bỏ tham số không phải số
    });
  });

  test('đọc chuỗi ngày như `new DateTimeImmutable()` (ca đối chiếu bằng chính FormulaEvaluator.php, 01/12/2026)', () {
    expect(tinh('date_diff(b, a)', {'a': '2026-02-30', 'b': '2026-03-02'}), 0); // PHP dồn 30/02 → 02/03
    expect(tinh('date_diff(b, a)', {'a': '2026-13-01', 'b': '2026-03-02'}), isNull);
    expect(tinh('date_diff(b, a)', {'a': '2026-10-15 25:00', 'b': '2026-10-17'}), isNull);
    expect(tinh('date_diff(b, a)', {'a': '2026-10-15T08:00:00', 'b': '2026-10-17'}), 2);
    expect(tinh('date_diff(b, a)', {'a': '2026-10-15 8:00', 'b': '2026-10-17'}), 2);
    // Vắng múi giờ = giờ Việt Nam: 07:00 UTC = 14:00 (+07) ⇒ tới 15:00 là 1 giờ.
    expect(tinh('hour_diff(b, a)', {'a': '2026-10-15 07:00:00+00:00', 'b': '2026-10-15 15:00'}), 1);
    expect(tinh('round(hour_diff(b, a))', {'a': '2026-10-16 08:00', 'b': '2026-10-16 09:40'}), 2);
    // Múi dạng `+07` (chữ timestamptz của PostgreSQL) và `+0700`.
    expect(tinh('hour_diff(b, a)', {'a': '2026-10-15 08:00 +7', 'b': '2026-10-15 09:00'}), 1);
    expect(tinh('hour_diff(b, a)', {'a': '2026-10-15 08:00:00+7:00', 'b': '2026-10-15 09:00'}), 1);
    expect(tinh('hour_diff(b, a)', {'a': '2026-10-15t08:00', 'b': '2026-10-15 09:00'}), 1);
    expect(tinh('hour_diff(b, a)', {'a': '2026-10-15 01:00:00z', 'b': '2026-10-15 09:00'}), 1);
    expect(tinh('hour_diff(b, a)', {'a': '2026-10-15 08:00:60', 'b': '2026-10-15 09:00'}), 0.98);
    expect(tinh('hour_diff(b, a)', {'a': '2026-10-15 08:00:61', 'b': '2026-10-15 09:00'}), isNull);
    // Số ngày vô cực ⇒ (int) = 0 như PHP, không làm rỗng cả công thức.
    expect(tinh('date_diff(date_add(d, 1${'0' * 400}), d)', {'d': '2026-10-15'}), 0); // số 1e400 = INF ⇒ (int) 0
    // Phút của múi: `+7:0`/`+07:5` nhận; `+07:60`/`+0760`/`+7:99` PHP từ chối; `+079` = +01:19.
    expect(tinh('hour_diff(b, a)', {'a': '2026-10-15 08:00+7:0', 'b': '2026-10-15 09:00'}), 1);
    expect(tinh('hour_diff(b, a)', {'a': '2026-10-15 08:00+07:5', 'b': '2026-10-15 09:00'}), 1.08);
    expect(tinh('hour_diff(b, a)', {'a': '2026-10-15 08:00+07:60', 'b': '2026-10-15 09:00'}), isNull);
    expect(tinh('hour_diff(b, a)', {'a': '2026-10-15 08:00+0760', 'b': '2026-10-15 09:00'}), isNull);
    expect(tinh('hour_diff(b, a)', {'a': '2026-10-15 08:00+7:99', 'b': '2026-10-15 09:00'}), isNull);
    expect(tinh('hour_diff(b, a)', {'a': '2026-10-15 08:00+079', 'b': '2026-10-15 09:00'}), -4.68);
    expect(tinh('hour_diff(b, a)', {'a': '2026-12-01 08:00:00+07', 'b': '2026-12-01 09:00'}), 1);
    expect(tinh('hour_diff(b, a)', {'a': '2026-12-01 08:00:00+0700', 'b': '2026-12-01 09:00'}), 1);
    // date_diff khi HAI vế khác múi: PHP lấy số ngày TRỌN giữa hai mốc 00:00 tuyệt đối.
    expect(tinh('date_diff(a, b)', {'a': '2026-10-16', 'b': '2026-10-15T00:00:00Z'}), 0);
    expect(tinh('date_diff(a, b)', {'a': '2026-10-16', 'b': '2026-10-15T23:00:00+09:00'}), 1);
    expect(tinh('date_diff(a, b)', {'a': '2026-10-16 23:00+09:00', 'b': '2026-10-15'}), 0);
    expect(tinh('date_diff(a, b)', {'a': '2026-10-16', 'b': '2026-10-14T00:00:00-05:00'}), 1);
  });

  test('blank_if_missing: ô tham chiếu là NGÀY (không phải số) ⇒ kết quả rỗng như FormValidator::formulaValue', () {
    const c = FormulaConfig(expr: 'date_diff(b, a)', blankIfMissing: true);
    expect(FormulaEvaluator.value(c, (k) => {'a': '2026-10-15', 'b': '2026-10-17'}[k]), isNull);
    const khong = FormulaConfig(expr: 'date_diff(b, a) + 1');
    expect(FormulaEvaluator.value(khong, (k) => {'a': '2026-10-15', 'b': '2026-10-17'}[k]), 3);
  });

  test('vế không phải số giữa biểu thức con: vẫn đọc hết token như server (max(a / 0 * 2, 5) = 5)', () {
    expect(tinh('max(a / b * 2, 5)', {'a': 1, 'b': 0}), 5);
    expect(tinh('max(a / b + 2, 5)', {'a': 1, 'b': 0}), 5);
    expect(tinh('min(d * 2, 3)', {'d': '2026-10-17'}), 3);
  });
}
