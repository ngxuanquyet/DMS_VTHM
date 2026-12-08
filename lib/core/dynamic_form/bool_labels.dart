/// Cặp nhãn của ô Đúng/Sai (chốt 08/12/2026): ô vẽ HAI NÚT thay công tắc, admin chọn cặp nhãn cho từng ô — `yes_no`
/// (Có/Không, mặc định khi vắng khoá) hoặc `true_false` (Đúng/Sai). Giá trị vẫn là `true`/`false`; chưa bấm = `null`.
///
/// Đọc từ khoá phẳng `bool_labels` (schema form điểm bán) hoặc `config.bool_labels` (biểu mẫu thị trường) — cùng
/// `BoolLabelsConfig` phía server. Dùng chung cho [DynamicFormBuilder] và [MarketFormRenderer].
class BoolLabels {
  BoolLabels._();

  /// Giá trị khoá của cặp Đúng/Sai.
  static const String trueFalse = 'true_false';

  /// Cặp [đúng, sai] của ô: `json` là định nghĩa ô (khoá phẳng hoặc `config`) hoặc chính `config`.
  static (String, String) of(dynamic json) {
    if (json is Map) {
      final cfg = json['config'];
      final key = json['bool_labels'] ?? (cfg is Map ? cfg['bool_labels'] : null);
      if (key == trueFalse) return ('Đúng', 'Sai');
    }
    return ('Có', 'Không');
  }

  /// Giá trị đã lưu → `true` / `false` / `null` (chưa trả lời). Cùng tập «đúng» với `FieldInputType::TRUE_VALUES`.
  static bool? valueOf(dynamic v) {
    if (v == null) return null;
    if (v == true || v == 1 || v == '1' || v == 'true') return true;
    if (v == false || v == 0 || v == '0' || v == 'false') return false;
    return null;
  }
}
