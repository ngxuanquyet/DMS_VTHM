/// Đọc / hiện chữ số người dùng gõ ở ô SỐ — CÙNG luật với máy chủ (`FormValidator::normalizeNumberString`).
///
/// - Hai loại dấu («1.234,5», «1,234.5») ⇒ dấu CUỐI là thập phân, loại kia là hàng nghìn.
/// - Một loại dấu, nhiều lần («1.234.567») ⇒ hàng nghìn.
/// - Một dấu duy nhất + đúng ba chữ số sau, nhóm đầu 1–3 chữ số không bắt đầu bằng 0 («1.500», «1,500») ⇒ hàng nghìn; còn lại
///   («12,5», «0.500») ⇒ thập phân.
///
/// Đọc ở app chứ không gửi chữ thô: công thức, điều kiện hiện ô và giới hạn min / max cần số ngay khi gõ.
class NumberText {
  NumberText._();

  static final _spaces = RegExp(r'[\s\u00A0\u202F]');
  static final _spaced = RegExp(r'^[+-]?[0-9]{1,3}([\s\u00A0\u202F][0-9]{3})+([.,][0-9]+)?$');
  static final _shape = RegExp(r'^([+-]?)(\d+)((?:[.,]\d+)*)$');
  static final _leadingSep = RegExp(r'^[+-]?[.,]\d+$');
  static final _groupHead = RegExp(r'^[1-9]\d{0,2}$');

  /// Số đọc được, hoặc `null` khi trống / sai dạng. Dấu ở cuối («12,») là đang gõ dở ⇒ đọc phần trước.
  static num? parse(String text) {
    var s = text.trim();
    if (s.endsWith('.') || s.endsWith(',')) s = s.substring(0, s.length - 1);
    if (_spaces.hasMatch(s)) {
      final m = _spaced.firstMatch(s);
      // Phần lẻ đúng ba chữ số («1 500.000») có thể là nhóm trộn ⇒ mơ hồ.
      if (m == null || (m.group(2)?.length ?? 0) == 4) return null;
      return num.tryParse(s.replaceAll(_spaces, '').replaceAll(',', '.'));
    }
    if (_leadingSep.hasMatch(s)) return num.tryParse(s.replaceAll(',', '.')); // «,5»
    final m = _shape.firstMatch(s);
    if (m == null) return null;
    final (sign, head, tail) = (m.group(1)!, m.group(2)!, m.group(3)!);
    if (tail.isEmpty) return num.tryParse('$sign$head');

    final seps = [for (final x in RegExp('[.,]').allMatches(tail)) x[0]!];
    final groups = tail.substring(1).split(RegExp('[.,]'));
    final thousands = seps.length == 1 && groups.first.length == 3 && _groupHead.hasMatch(head);
    String? decimal;
    if (seps.toSet().length > 1 || (seps.length == 1 && !thousands)) {
      decimal = groups.removeLast();
      if (seps.take(seps.length - 1).contains(seps.last)) return null; // dấu thập phân xuất hiện hơn một lần
    }
    if (groups.isNotEmpty && !_groupHead.hasMatch(head)) return null;
    if (groups.any((g) => g.length != 3)) return null;
    return num.tryParse('$sign$head${groups.join()}${decimal == null ? '' : '.$decimal'}');
  }

  /// Giá trị để ghi vào câu trả lời: trống ⇒ `null`; đọc được ⇒ số; sai dạng ⇒ GIỮ chữ đã gõ để lúc kiểm báo lỗi ([isMalformed]),
  /// không âm thầm bỏ.
  static Object? toAnswer(String text) => text.trim().isEmpty ? null : (parse(text) ?? text.trim());

  /// Giá trị đang giữ của ô số là chữ sai dạng.
  static bool isMalformed(Object? value) => value is String && value.trim().isNotEmpty && num.tryParse(value.trim()) == null && parse(value) == null;

  static const malformedError = 'nhập sai dạng số. Ví dụ đúng: 1500 hoặc 12,5';

  /// Chữ hiện cho [value]. Số có đúng ba chữ số lẻ (1.302) thêm số 0 cuối, không thì sửa ô là bị đọc lại thành 1302.
  static String format(Object? value) {
    if (value == null) return '';
    final s = value.toString();
    return value is num && s.contains('.') && !s.contains('e') && parse(s) != value ? '${s}0' : s;
  }
}
