/// Ô CÔNG THỨC (`input_type = formula`) của biểu mẫu động — bộ tính + định dạng DÙNG CHUNG cho biểu mẫu điểm bán
/// (`DynamicFormBuilder`) và biểu mẫu thị trường (`MarketFormRenderer`).
///
/// App tính để HIỂN THỊ (kể cả offline); server tính lại và lưu. Bản này CHÉP NGỮ NGHĨA của server — sửa một bên thì
/// sửa cả bên kia:
///  - [evaluate] ↔ `common/modules/formfield/services/FormulaEvaluator.php::evaluate()`: số, mã ô, `+ - * /`, ngoặc, dấu
///    một ngôi, `round(x[, n])` (nửa ra xa số 0), `min/max` (bỏ tham số rỗng), `sum(bang.cot)`, `count(bang)`; có thể mở
///    đầu `=`. Ô trống / không phải số đọc thành 0; chia 0 chỉ làm BIỂU THỨC CON rỗng; một vế rỗng ⇒ phép tính rỗng
///    (vẫn đọc hết token như PHP). Tính bằng double (PHP tràn int thì sang float). KHÔNG eval, không ném lỗi.
///  - [value] ↔ `FormValidator::formulaValue()`: cờ `blank_if_missing` (ô tham chiếu trống ⇒ kết quả rỗng) + làm tròn
///    theo `decimals` (chỉ khi có cấu hình).
///  - [computeAll] ↔ `FormValidator::computeFormulas()`: tính trên TOÀN BỘ giá trị (kể cả ô ẩn), ghi kết quả ĐÃ làm tròn
///    ngược vào dữ liệu, lặp tới khi đứng yên.
///  - Hàm ngày ↔ `FormulaEvaluator::call()`: `date_diff(a, b)` (số ngày a − b, bỏ phần giờ) · `date_add(d, n)` (cộng n
///    ngày, ra chuỗi `Y-m-d` — chỉ dùng làm tham số ngày của hàm khác: ô công thức app chỉ giữ SỐ, nên ô có kết quả là ngày hiện
///    rỗng và công thức khác đọc ô đó cũng rỗng, trong khi server lưu chuỗi ngày — chỉ gặp ở ô dùng chung không bật
///    `blank_if_missing`, vì màn soạn biểu mẫu điểm bán/thị trường không mở hàm ngày) · `hour_diff(a, b)` (số
///    giờ a − b tính tới phút, làm tròn 2 chữ số; ô chỉ có ngày tính từ 00:00). Tham số ngày = chuỗi
///    `Y-m-d[ H:i[:s]]` (ô ngày app lưu `yyyy-MM-dd` / `yyyy-MM-dd HH:mm`), giờ không kèm múi = giờ Việt Nam như server.
///    Không phải ngày / thiếu tham số ⇒ rỗng. Chưa chép: `date_add_months`, so sánh, `if` (màn soạn biểu mẫu điểm bán +
///    thị trường chỉ mở `round/min/max` — `FormulaFieldConfig::FUNCTIONS`).
class FormulaEvaluator {
  FormulaEvaluator._();

  static final RegExp _dateLike = RegExp(r'^\d{4}-\d{2}-\d{2}');

  /// Tính [formula]; [read] trả giá trị thô của ô theo mã (bảng lặp: danh sách map). `null` = không tính được.
  static num? evaluate(String? formula, dynamic Function(String code) read) {
    final src = _strip(formula);
    if (src.isEmpty) return null;
    try {
      final tokens = _tokenize(src);
      if (tokens == null || tokens.isEmpty) return null;
      final p = _Parser(tokens, read);
      final v = p.expr();
      if (!p.done) return null;
      if (v is! double || !v.isFinite) return null; // chuỗi ngày (`date_add`) không phải giá trị ô công thức số
      return v;
    } catch (_) {
      return null;
    }
  }

  /// Mã các ô được tham chiếu (định danh không theo sau bởi `(`); cú pháp không tách được ⇒ rỗng.
  static List<String> referencedFields(String? formula) {
    final tokens = _tokenize(_strip(formula));
    if (tokens == null) return const [];
    final out = <String>[];
    for (var i = 0; i < tokens.length; i++) {
      final t = tokens[i];
      if (t.kind != _K.ident) continue;
      if (i + 1 < tokens.length && tokens[i + 1].kind == _K.lparen) continue;
      if (!out.contains(t.text)) out.add(t.text);
    }
    return out;
  }

  /// Giá trị MỘT ô công thức theo cấu hình: `blankIfMissing` ⇒ ô tham chiếu trống / không phải số cho kết quả rỗng;
  /// `decimals` có ⇒ làm tròn kết quả (số ô sau và `show_if` đọc là số ĐÃ làm tròn).
  static num? value(FormulaConfig config, dynamic Function(String code) read) {
    if (config.blankIfMissing) {
      for (final ref in referencedFields(config.expr)) {
        if (!_isNumeric(read(ref))) return null;
      }
    }
    final v = evaluate(config.expr, read);
    final d = config.decimals;
    if (v == null || d == null) return v;
    return roundHalfAway(v, d.clamp(0, 4));
  }

  /// Tính mọi ô công thức ([configs] theo đúng thứ tự khai báo) trên [data] — TOÀN BỘ giá trị, kể cả ô đang ẩn và giá
  /// trị đang lưu. Kết quả ghi ngược vào bản sao dữ liệu để công thức khác đọc; lặp tới khi đứng yên, tối đa số ô công
  /// thức lượt (đủ cho chuỗi phụ thuộc dài nhất bất kể thứ tự, vòng tròn thì dừng ở trần) — như server.
  static Map<String, num?> computeAll(Map<String, FormulaConfig> configs, Map<String, dynamic> data) {
    final out = <String, num?>{};
    if (configs.isEmpty) return out;
    final work = Map<String, dynamic>.from(data);
    for (var lap = 0; lap < configs.length; lap++) {
      var changed = false;
      configs.forEach((code, cfg) {
        final v = value(cfg, (c) => work[c]);
        if (!out.containsKey(code) || out[code] != v) changed = true;
        out[code] = v;
        work[code] = v;
      });
      if (!changed) break;
    }
    return out;
  }

  /// Ép giá trị ô về số; trống / không phải số ⇒ `null` (dùng cho màn xem giá trị đã lưu).
  static num? toNum(dynamic v) {
    if (v is num) return v.isFinite ? v : null;
    if (v is String) {
      final n = double.tryParse(v.trim());
      return n != null && n.isFinite ? n : null;
    }
    return null;
  }

  /// Khớp `is_int || is_float || is_numeric(trim(chuỗi))` của server.
  static bool _isNumeric(dynamic v) => toNum(v) != null;

  /// Ép giá trị ô về số cho phép tính — trống / không phải số ⇒ 0 (khớp `toNum` của server).
  static double _num0(dynamic v) => toNum(v)?.toDouble() ?? 0;

  /// Làm tròn [digits] chữ số thập phân, nửa ra xa số 0 (khớp `round()` PHP). Dời dấu phẩy bằng chuỗi mũ
  /// (`1.005e2` = 100.5) thay vì nhân `10^n` (`1.005 * 100` = 100.4999…).
  static num roundHalfAway(num x, int digits) {
    if (!x.isFinite) return x;
    final d = digits < 0 ? 0 : digits;
    final abs = x.abs().toDouble();
    var scaled = double.tryParse('${abs}e$d') ?? abs * _pow10(d);
    if (!scaled.isFinite) scaled = abs * _pow10(d);
    if (scaled.abs() >= 9e15) return x; // vượt độ chính xác double: không còn phần lẻ để làm tròn
    final r = scaled.round();
    final back = double.tryParse('${r}e-$d') ?? r / _pow10(d);
    final out = x < 0 ? -back : back;
    return out == 0 ? 0 : out; // bỏ -0
  }

  static double _pow10(int n) {
    var p = 1.0;
    for (var i = 0; i < n; i++) {
      p *= 10;
    }
    return p;
  }

  /// Định dạng kết quả để HIỂN THỊ: làm tròn [decimals] (0–4), phân cách kiểu Việt Nam (`.` hàng nghìn, `,` thập phân),
  /// đủ [decimals] chữ số; [format] = `currency` thêm ` đ`. `null` ⇒ chuỗi rỗng.
  static String format(num? value, {String format = 'number', int decimals = 0}) {
    if (value == null || !value.isFinite) return '';
    final d = decimals.clamp(0, 4);
    final rounded = roundHalfAway(value, d);
    final fixed = rounded.abs().toStringAsFixed(d);
    final parts = fixed.split('.');
    final intPart = parts[0];
    final buf = StringBuffer();
    for (var i = 0; i < intPart.length; i++) {
      if (i > 0 && (intPart.length - i) % 3 == 0) buf.write('.');
      buf.write(intPart[i]);
    }
    var s = buf.toString();
    if (d > 0 && parts.length > 1) s = '$s,${parts[1]}';
    if (rounded < 0) s = '-$s';
    return format == 'currency' ? '$s đ' : s;
  }

  /// Định dạng theo cấu hình ô (vắng `decimals` = 0); không có cấu hình (màn xem chỉ có giá trị đã lưu) ⇒ dạng số, giữ
  /// số lẻ sẵn có (≤ 4).
  static String formatWith(num? value, FormulaConfig? config) => format(
        value,
        format: config?.format ?? 'number',
        decimals: config != null ? (config.decimals ?? 0) : _autoDecimals(value),
      );

  static int _autoDecimals(num? v) {
    if (v == null || v is int || !v.isFinite || v == v.truncate()) return 0;
    final s = v.toString();
    final dot = s.indexOf('.');
    if (dot < 0 || s.contains('e')) return 4;
    return (s.length - dot - 1).clamp(0, 4);
  }

  static String _strip(String? formula) {
    var src = (formula ?? '').trim();
    if (src.startsWith('=')) src = src.substring(1).trim();
    return src;
  }

  /// Tách token như server (`[0-9.]+`, `[A-Za-z_][A-Za-z0-9_.]*`, toán tử, ngoặc, phẩy); ký tự lạ ⇒ `null`.
  static List<_Tok>? _tokenize(String s) {
    final out = <_Tok>[];
    var i = 0;
    while (i < s.length) {
      final c = s[i];
      if (c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f' || c == '\v') {
        i++;
        continue;
      }
      if (_isDigit(c)) {
        var j = i;
        while (j < s.length && (_isDigit(s[j]) || s[j] == '.')) {
          j++;
        }
        out.add(_Tok(_K.num, s.substring(i, j)));
        i = j;
        continue;
      }
      if (_isIdentStart(c)) {
        var j = i;
        while (j < s.length && (_isIdentStart(s[j]) || _isDigit(s[j]) || s[j] == '.')) {
          j++;
        }
        out.add(_Tok(_K.ident, s.substring(i, j)));
        i = j;
        continue;
      }
      final kind = switch (c) {
        '+' || '-' || '*' || '/' => _K.op,
        '(' => _K.lparen,
        ')' => _K.rparen,
        ',' => _K.comma,
        _ => null,
      };
      if (kind == null) return null;
      out.add(_Tok(kind, c));
      i++;
    }
    return out;
  }

  static bool _isDigit(String c) => c.codeUnitAt(0) >= 48 && c.codeUnitAt(0) <= 57;

  static bool _isIdentStart(String c) {
    final u = c.codeUnitAt(0);
    return (u >= 65 && u <= 90) || (u >= 97 && u <= 122) || u == 95;
  }
}

/// Cấu hình một ô công thức.
class FormulaConfig {
  /// Biểu thức (có thể mở đầu bằng `=`).
  final String expr;

  /// `number` | `currency`.
  final String format;

  /// Số chữ số thập phân 0–4; `null` = không cấu hình (server không làm tròn giá trị lưu, hiển thị 0 số lẻ).
  final int? decimals;

  /// Ô tham chiếu trống ⇒ kết quả rỗng (vắng/false = coi là 0 như server).
  final bool blankIfMissing;

  const FormulaConfig({required this.expr, this.format = 'number', this.decimals, this.blankIfMissing = false});

  /// Đọc từ map: [exprKey] là khoá biểu thức, [blankKey] là khoá cờ trống-thì-rỗng — schema điểm bán `formula:
  /// {expr, format, decimals, blank}`, `config` biểu mẫu thị trường `{formula, format, decimals, blank_if_missing}`.
  /// Không phải map / thiếu biểu thức ⇒ `null`. Chịu giá trị lệch kiểu (chuỗi số…).
  static FormulaConfig? fromMap(dynamic raw, {String exprKey = 'expr', String blankKey = 'blank'}) {
    if (raw is! Map) return null;
    final expr = raw[exprKey]?.toString().trim() ?? '';
    if (expr.isEmpty) return null;
    final fmt = raw['format']?.toString() == 'currency' ? 'currency' : 'number';
    final rawDec = raw['decimals'];
    final dec = rawDec is num ? rawDec.toInt() : int.tryParse(rawDec?.toString() ?? '');
    final blank = raw[blankKey];
    return FormulaConfig(
      expr: expr,
      format: fmt,
      decimals: dec?.clamp(0, 4),
      blankIfMissing: blank == true || blank == 1 || blank == '1' || blank == 'true',
    );
  }

  Map<String, dynamic> toJson() =>
      {'expr': expr, 'format': format, if (decimals != null) 'decimals': decimals, 'blank': blankIfMissing};
}

enum _K { num, ident, op, lparen, rparen, comma }

class _Tok {
  final _K kind;
  final String text;
  const _Tok(this.kind, this.text);
}

/// Parser đệ quy xuống chép đúng `FormulaEvaluator.php`: `null` = biểu thức con không tính được nhưng vẫn đọc hết token của
/// nó như PHP (token còn dư ở mức ngoài cùng ⇒ cả công thức rỗng).
class _Parser {
  final List<_Tok> tokens;
  final dynamic Function(String code) read;
  int pos = 0;

  _Parser(this.tokens, this.read);

  bool get done => pos >= tokens.length;

  _Tok? _peek() => pos < tokens.length ? tokens[pos] : null;

  /// Lấy token và LUÔN tiến con trỏ (kể cả khi đã hết — như `$this->tokens[$this->pos++] ?? null`).
  _Tok? _next() {
    final t = pos < tokens.length ? tokens[pos] : null;
    pos++;
    return t;
  }

  /// Giá trị: `double`, chuỗi ngày `String` (ô ngày, `date_add`) hoặc `null`. Vế không phải số ⇒ phép tính rỗng nhưng VẪN
  /// đọc hết token như server — trả sớm thì token dư làm hỏng cả biểu thức bao ngoài (`max(a / 0 * 2, 5)` phải ra 5).
  Object? expr() {
    var left = _term();
    while (true) {
      final t = _peek();
      if (t == null || t.kind != _K.op || (t.text != '+' && t.text != '-')) return left;
      pos++;
      final right = _term();
      left = left is double && right is double ? (t.text == '+' ? left + right : left - right) : null;
    }
  }

  Object? _term() {
    var left = _unary();
    while (true) {
      final t = _peek();
      if (t == null || t.kind != _K.op || (t.text != '*' && t.text != '/')) return left;
      pos++;
      final right = _unary();
      if (left is! double || right is! double || (t.text == '/' && right == 0)) {
        left = null; // không phải số / chia 0 ⇒ biểu thức con rỗng
      } else {
        left = t.text == '/' ? left / right : left * right;
      }
    }
  }

  Object? _unary() {
    final t = _peek();
    if (t != null && t.kind == _K.op && (t.text == '-' || t.text == '+')) {
      pos++;
      final v = _unary();
      if (t.text == '+') return v;
      return v is double ? -v : null;
    }
    return _atom();
  }

  Object? _atom() {
    final t = _next();
    if (t == null) return null;
    switch (t.kind) {
      case _K.num:
        return _numeric(t.text);
      case _K.lparen:
        final v = expr();
        final close = _next();
        return close != null && close.kind == _K.rparen ? v : null;
      case _K.ident:
        if (_peek()?.kind == _K.lparen) return _call(t.text.toLowerCase());
        if (t.text.contains('.')) return null; // `bang.cot` ngoài sum()
        final raw = read(t.text);
        if (raw is String && FormulaEvaluator._dateLike.hasMatch(raw)) return raw; // chuỗi ngày: tham số hàm ngày
        return FormulaEvaluator._num0(raw);
      default:
        return null;
    }
  }

  /// `is_numeric` của PHP cho token số (`[0-9.]+`): đúng một dấu chấm tối đa, không kết thúc… `1.` vẫn hợp lệ.
  static double? _numeric(String s) {
    if ('.'.allMatches(s).length > 1) return null;
    return double.tryParse(s.endsWith('.') ? '${s}0' : s);
  }

  List<Object?>? _args() {
    _next(); // '('
    final out = <Object?>[];
    if (_peek()?.kind == _K.rparen) {
      pos++;
      return out;
    }
    while (true) {
      out.add(expr());
      final t = _next();
      if (t == null) return null;
      if (t.kind == _K.rparen) return out;
      if (t.kind != _K.comma) return null;
    }
  }

  /// Tham số thô `(ident)` cho `sum(bang.cot)` / `count(bang)`.
  String? _rawIdentArg() {
    if (_peek()?.kind != _K.lparen) return null;
    final save = pos;
    pos++;
    final id = _next();
    final close = _next();
    if (id != null && id.kind == _K.ident && close != null && close.kind == _K.rparen) return id.text;
    pos = save;
    return null;
  }

  Object? _call(String name) {
    if (name == 'sum' || name == 'count') {
      final path = _rawIdentArg();
      if (path == null) return null;
      if (name == 'count') {
        final rows = read(path);
        return rows is List ? rows.length.toDouble() : 0.0;
      }
      final dot = path.indexOf('.');
      final table = dot < 0 ? path : path.substring(0, dot);
      final col = dot < 0 ? '' : path.substring(dot + 1);
      final rows = read(table);
      if (rows is! List || col.isEmpty) return 0.0;
      return rows.fold<double>(0, (a, r) => a + FormulaEvaluator._num0(r is Map ? r[col] : null));
    }

    final args = _args();
    if (args == null) return null;
    switch (name) {
      case 'round':
        final x = args.isEmpty ? null : args[0];
        if (x is! double) return null;
        final n = args.length > 1 ? args[1] : null;
        final digits = n is double ? (n.truncate() < 0 ? 0 : n.truncate()) : 0;
        return FormulaEvaluator.roundHalfAway(x, digits).toDouble();
      case 'min':
      case 'max':
        final vals = args.whereType<double>().toList(); // bỏ tham số rỗng / không phải số
        if (vals.isEmpty) return null;
        return vals.reduce((a, b) => name == 'min' ? (b < a ? b : a) : (b > a ? b : a));
      case 'date_diff':
        final a = _Ngay.of(args.isNotEmpty ? args[0] : null);
        final b = _Ngay.of(args.length > 1 ? args[1] : null);
        if (a == null || b == null) return null;
        // `diff()->days` giữa hai mốc 00:00 (mỗi vế theo múi của chính nó) = số ngày TRỌN, cắt về phía 0.
        return ((a.midnightEpoch - b.midnightEpoch) ~/ 86400).toDouble();
      case 'hour_diff':
        final a = _Ngay.of(args.isNotEmpty ? args[0] : null);
        final b = _Ngay.of(args.length > 1 ? args[1] : null);
        if (a == null || b == null) return null;
        // `intdiv(timestamp, 60)` từng vế (bỏ giây) — `~/` cũng cắt về phía 0.
        final minutes = a.epochSeconds ~/ 60 - b.epochSeconds ~/ 60;
        return FormulaEvaluator.roundHalfAway(minutes / 60, 2).toDouble();
      case 'date_add':
        final d = _Ngay.of(args.isNotEmpty ? args[0] : null);
        final n = args.length > 1 ? args[1] : null;
        if (d == null || n is! double) return null;
        // `(int) $n` cắt phần lẻ (INF/NAN ⇒ 0); cộng theo LỊCH (UTC không có giờ mùa hè) rồi bỏ phần giờ như `format('Y-m-d')`.
        // Số ngày vượt tầm DateTime ⇒ chỉ biểu thức con này rỗng, không để ngoại lệ làm rỗng cả công thức.
        final DateTime r;
        try {
          r = DateTime.utc(d.day.year, d.day.month, d.day.day + (n.isFinite ? n.truncate() : 0));
        } catch (_) {
          return null;
        }
        String p2(int x) => x.toString().padLeft(2, '0');
        return '${r.year.toString().padLeft(4, '0')}-${p2(r.month)}-${p2(r.day)}';
      default:
        return null; // hàm ngoài whitelist
    }
  }
}

/// Một tham số NGÀY của hàm ngày ↔ `FormulaEvaluator::date()` (`new DateTimeImmutable($v)`): chuỗi `Y-m-d[( |T)H:i[:s[.f]]]`
/// kèm múi tuỳ chọn `Z` / `±hh[[:]mm]`; vắng múi = giờ Việt Nam (`AppFormat::TIMEZONE` Asia/Ho_Chi_Minh, +07:00 không đổi
/// mùa; trước 13/06/1975 PHP tính +08:00 — app không chép). Số vượt ngưỡng PHP vẫn nhận (tháng/ngày 00, ngày 29–31 tháng
/// ngắn, giờ 24, giây 60) được DỒN sang mốc kế như PHP; ngưỡng PHP từ chối (tháng > 12, ngày > 31, phút > 59, giây > 60,
/// giờ > 24, phút múi > 59) ⇒ `null`. Dạng lạ khác PHP còn đoán được (chữ múi giờ quân sự, `GMT+7`, tên múi, giờ không
/// phút `T08`, giờ ngăn bằng dấu chấm, múi tới giây…) app coi là không phải ngày; `date_add` vượt tầm `DateTime`
/// (~±1e8 ngày) app ra rỗng, PHP vẫn ra ngày.
class _Ngay {
  /// Ngày theo LỊCH của chính chuỗi (dựng bằng UTC, không giờ) — cho `date_add`.
  final DateTime day;

  /// Mốc tuyệt đối (giây từ 1970, đã trừ múi giờ) — cho `hour_diff`.
  final int epochSeconds;

  /// Mốc tuyệt đối của 00:00 ngày đó theo múi của chính chuỗi (`setTime(0, 0)`) — cho `date_diff`.
  final int midnightEpoch;

  const _Ngay(this.day, this.epochSeconds, this.midnightEpoch);

  static final RegExp _re = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2})(?:(?:[Tt]|[ \t]+)(\d{1,2}):(\d{1,2})(?::(\d{1,2})(?:\.\d+)?)?)?[ \t]*(?:([Zz])|([+-])(\d{1,2})(?::(\d{1,2})|(\d{2}))?)?[ \t]*$');

  static _Ngay? of(Object? v) {
    if (v is! String) return null;
    final m = _re.firstMatch(v);
    if (m == null) return null;
    int g(int i) => int.parse(m.group(i) ?? '0');
    final y = g(1), mo = g(2), d = g(3), h = g(4), mi = g(5), s = g(6);
    if (mo > 12 || d > 31 || h > 24 || mi > 59 || s > 60) return null; // PHP nhận giây 60 (dồn sang phút kế)
    var offsetMin = 7 * 60;
    if (m.group(7) != null) {
      offsetMin = 0; // `Z`
    } else if (m.group(8) != null) {
      // `+7` · `+07` · `+7:0` · `+07:00` · `+0700`; PHP từ chối phút > 59 ở dạng có `:` và dạng 4 chữ số (dạng 3 chữ số
      // `+079` = 79 phút, PHP không chặn — regex tách thành giờ `0` + phút `79`, cùng tổng).
      final hh = m.group(9)!;
      final mm = m.group(10) ?? m.group(11) ?? '0';
      if ((m.group(10) != null || hh.length == 2) && int.parse(mm) > 59) return null;
      final mag = int.parse(hh) * 60 + int.parse(mm);
      offsetMin = m.group(8) == '-' ? -mag : mag;
    }
    final wall = DateTime.utc(y, mo, d, h, mi, s);
    final day = DateTime.utc(wall.year, wall.month, wall.day);
    return _Ngay(
      day,
      wall.millisecondsSinceEpoch ~/ 1000 - offsetMin * 60,
      day.millisecondsSinceEpoch ~/ 1000 - offsetMin * 60,
    );
  }
}
