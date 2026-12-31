import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import '../widgets/app_button.dart';
import '../widgets/app_snackbar.dart';
import 'bool_labels.dart';
import 'choice_other.dart';
import 'formula_evaluator.dart';
import 'models/dynamic_form_field.dart';
import 'repeat_group.dart';
import 'widgets/display_matrix_field_widget.dart';
import 'widgets/dynamic_form_field_wrapper.dart';
import '../widgets/form_fields/form_field_parts.dart';
import '../widgets/form_fields/form_template_parts.dart';
import 'widgets/formula_field_widget.dart';
import 'widgets/boolean_field_widget.dart';
import 'widgets/datetime_field_widget.dart';
import 'widgets/gps_coordinates_field_widget.dart';
import 'widgets/gps_field_widget.dart';
import 'widgets/heading_field_widget.dart';
import 'widgets/long_text_field_widget.dart';
import 'widgets/multiple_choice_field_widget.dart';
import 'widgets/number_field_widget.dart';
import '../utils/number_text.dart';
import 'widgets/photo_field_widget.dart';
import 'widgets/rating_field_widget.dart';
import 'widgets/repeat_group_field_widget.dart';
import 'widgets/single_choice_field_widget.dart';
import 'widgets/text_field_widget.dart';
import '../widgets/location_field_widget.dart';
import '../widgets/erp_partner_field_widget.dart';
import '../widgets/geo_select_field_widget.dart';
import '../widgets/note_field_widget.dart';
import '../utils/phone_utils.dart';
import '../map/app_map_location_card.dart';
import 'widgets/product_sku_picker.dart';

class DynamicFormBuilder extends StatefulWidget {
  /// Danh sách đặc tả các trường form nhận từ API
  final List<DynamicFormField> fields;

  /// Dữ liệu khởi tạo (Map key-value)
  final Map<String, dynamic> initialData;

  /// Callback khi có bất kỳ trường nào thay đổi giá trị
  final void Function(Map<String, dynamic> formData)? onChanged;

  /// Callback khi nhấn nút Lưu / Submit form
  final Future<void> Function(Map<String, dynamic> formData)? onSubmit;

  /// Text nút submit (nếu null sẽ không vẽ nút submit tự động)
  final String? submitButtonText;

  /// Đang submit (loading)
  final bool isSubmitting;

  /// Giữ ĐÚNG thứ tự [fields]: mỗi đoạn ô liền nhau cùng `section` là một khối, không gom ô cùng mục ở xa về một chỗ
  /// (màn tạo điểm bán theo Cấu hình trường điểm bán — chủ hệ thống 21/10/2026). Mặc định gom như cũ.
  final bool keepFieldOrder;

  /// Vẽ RIÊNG một số ô theo MÃ (vd `erp_links` — ô "Khách hàng ERP" của form điểm bán, #24331) — màn gọi cung cấp widget, form
  /// động giữ giá trị và lỗi như ô thường. `onChanged` của builder = [updateFieldValue].
  final Map<String, Widget Function(DynamicFormField field, dynamic value, String? errorText, ValueChanged<dynamic> onChanged)>?
      customFieldBuilders;

  /// Kiểm RIÊNG theo MÃ (chạy thay cho phép kiểm "bắt buộc" mặc định của ô đó): trả câu lỗi hoặc `null`.
  final Map<String, String? Function(DynamicFormField field, dynamic value)>? customValidators;

  /// Mã các ô đang ẨN theo điều kiện `show_if`, tính từ dữ liệu ĐANG nhập (gọi lại sau mỗi lần đổi giá trị). Ô ẩn: không
  /// vẽ, không kiểm bắt buộc, không có trong [DynamicFormBuilderState.getFormData] / `onSubmit` (giá trị đã gõ vẫn giữ
  /// trong form để hiện lại khi điều kiện đúng trở lại). `null` = không ô nào ẩn.
  final Set<String> Function(Map<String, dynamic> formData)? hiddenFieldsOf;

  /// Mã các ô đang BẮT BUỘC THEO ĐIỀU KIỆN (`required_if`, #25067), tính từ dữ liệu ĐANG nhập như [hiddenFieldsOf]. Ô trong tập
  /// được coi `isRequired = true` cả khi vẽ (dấu *) lẫn khi kiểm. `null` = không ô nào.
  final Set<String> Function(Map<String, dynamic> formData)? requiredFieldsOf;

  /// Giá trị NỀN cho ô công thức (màn sửa: giá trị đang lưu của điểm bán) — ô động không có trên form vẫn được công
  /// thức đọc như server (đang lưu + phần gửi). Giá trị trên form đè lên nền.
  final Map<String, dynamic> formulaBaseData;

  /// Giá trị ĐANG LƯU của bản ghi (màn sửa). Ô ma trận trùng giá trị này không được gửi đi ⇒ không kiểm: số do phiếu khảo
  /// sát áp vào hiện trạng (#24789) hoặc admin vừa nâng số ảnh tối thiểu không chặn lần sửa ô khác (#24698 vòng 4, C3).
  final Map<String, dynamic> savedData;

  /// Đang SỬA một bản ghi đã có (màn sửa điểm bán) — KHÔNG suy từ [savedData] rỗng hay không: điểm bán có thật vẫn có thể
  /// chưa có ô động nào. Nhóm trường lặp KHÔNG đổi so với [savedData] thì không kiểm (màn sửa không gửi, server không kiểm).
  final bool editing;

  const DynamicFormBuilder({
    super.key,
    required this.fields,
    this.initialData = const {},
    this.onChanged,
    this.onSubmit,
    this.submitButtonText,
    this.isSubmitting = false,
    this.keepFieldOrder = false,
    this.customFieldBuilders,
    this.customValidators,
    this.hiddenFieldsOf,
    this.requiredFieldsOf,
    this.formulaBaseData = const {},
    this.savedData = const {},
    this.editing = false,
  });

  @override
  State<DynamicFormBuilder> createState() => DynamicFormBuilderState();
}

class DynamicFormBuilderState extends State<DynamicFormBuilder> {
  final Map<String, dynamic> _formData = {};
  final Map<String, String?> _errors = {};
  final Map<String, FocusNode> _fieldFocusNodes = {};
  final Map<String, GlobalKey> _fieldKeys = {};

  /// Khoá dòng lỗi của ô ma trận SOS — dòng lỗi nằm cuối ô, cuộn tới đầu ô thì câu báo khuất ([focusField]).
  final Map<String, GlobalKey> _matrixErrorKeys = {};

  /// Ô chọn đang chọn «Khác…» (xem [ChoiceOther]): mã ô → chuỗi đang gõ (đã trim, có thể rỗng). Trạng thái giao diện —
  /// [_formData] chỉ chứa giá trị THẬT (chuỗi gõ tay đặt thẳng làm giá trị).
  final Map<String, String> _otherText = {};

  /// Địa chỉ bản đồ vừa tự điền vào `address` — lấy lại vị trí thì được thay, còn người dùng đã sửa tay thì giữ.
  String? _autoAddress;

  FocusNode _getFocusNode(String code) {
    return _fieldFocusNodes.putIfAbsent(code, () => FocusNode());
  }

  GlobalKey _getFieldKey(String code) {
    return _fieldKeys.putIfAbsent(code, () => GlobalKey());
  }

  @override
  void initState() {
    super.initState();
    _initializeData(preserveExisting: false);
  }

  @override
  void didUpdateWidget(covariant DynamicFormBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Khi widget cập nhật (rebuild, isSubmitting thay đổi, v.v.), luôn giữ lại toàn bộ dữ liệu người dùng đã nhập
    _initializeData(preserveExisting: true);
  }

  @override
  void dispose() {
    for (final node in _fieldFocusNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _initializeData({bool preserveExisting = false}) {
    final existingData = preserveExisting ? Map<String, dynamic>.from(_formData) : <String, dynamic>{};
    _formData.clear();

    for (final field in widget.fields) {
      // Khởi tạo trước key và focusNode cho trường
      _getFieldKey(field.code);
      _getFocusNode(field.code);
      // Ô trình bày (tiêu đề / ghi chú) không thu giá trị ⇒ KHÔNG có khoá trong [_formData]: không lọt vào dữ liệu gửi
      // đi, bản lưu nháp, hàng đợi, so sánh "đã thay đổi" — kể cả khi bản lưu cũ / dữ liệu điểm bán mang trùng mã.
      if (field.isDisplayOnly) continue;

      // Nếu người dùng đã nhập hoặc chỉnh sửa dữ liệu của trường này -> Giữ nguyên 100% không bị mất
      if (preserveExisting && existingData.containsKey(field.code) && existingData[field.code] != null) {
        _formData[field.code] = existingData[field.code];
      } else if (widget.initialData.containsKey(field.code)) {
        _formData[field.code] = widget.initialData[field.code];
        _untouchedDefaults.remove(field.code); // giá trị nạp vào là giá trị thật
      } else if (preserveExisting && existingData.containsKey(field.code)) {
        _formData[field.code] = existingData[field.code];
      } else if (field.initialValue != null) {
        // Giá trị điền sẵn theo cấu hình là giá trị THẬT người dùng thấy và chấp nhận — gửi đi như thường.
        _formData[field.code] = field.initialValue;
      } else {
        _untouchedDefaults.add(field.code);
        // Default fallbacks according to type
        switch (field.type) {
          case DynamicFormFieldType.multipleChoice:
            _formData[field.code] = <dynamic>[];
            break;
          case DynamicFormFieldType.photo:
            _formData[field.code] = <String>[];
            break;
          case DynamicFormFieldType.boolean:
            // Chưa bấm = chưa trả lời (`null`), không phải «Không» — ô bắt buộc phải chọn (chốt 08/12/2026). Ô ẨN trên app
            // (vẫn gửi dữ liệu) và ô CHỈ ĐỌC (không bấm được) ⇒ giữ `false` như trước, không thì ô bắt buộc chặn lưu mãi.
            _formData[field.code] = field.hiddenOnApp || field.isReadOnly ? false : null;
            break;
          case DynamicFormFieldType.rating:
            // Số sao hiện đầy trên form — người dùng thấy và chấp nhận ⇒ giá trị thật, không coi là mặc định chưa đụng.
            _formData[field.code] = (field.min ?? 5).toInt();
            _untouchedDefaults.remove(field.code);
            break;
          default:
            _formData[field.code] = null;
        }
      }
    }

    // Ô cho nhập «Khác…»: giá trị (nháp / bản ghi cũ) ngoài danh sách ⇒ chọn sẵn «Khác…» với chuỗi đó. Dựng lại giữ
    // nguyên trạng thái đang có (kể cả «Khác…» vừa chọn mà chưa gõ).
    if (!preserveExisting) _otherText.clear();
    for (final field in widget.fields) {
      if (!_allowsOther(field) || _otherText.containsKey(field.code)) continue;
      final optVals = field.options.map((o) => o.value);
      final v = _formData[field.code];
      final other = field.type == DynamicFormFieldType.multipleChoice
          ? ChoiceOther.foreignMulti(v, optVals)
          : ChoiceOther.foreignSingle(v, optVals);
      if (other != null) _otherText[field.code] = other;
    }

    // `address` không có ô riêng (admin ẩn) vẫn được ô Vị trí ghi vào — giữ qua mỗi lần dựng lại, không thì mất địa chỉ.
    if (!widget.fields.any((f) => f.code == 'address')) {
      final addr = existingData['address'] ?? widget.initialData['address'];
      if (addr != null) _formData['address'] = addr;
    }
  }

  /// Màn THÊM, ngay trước khi lưu: ô ĐỘNG chọn một / nhiều (không bật «Khác…») còn giữ lựa chọn admin ĐÃ GỠ (nháp lưu trước
  /// khi gỡ) ⇒ bỏ khỏi ô (cập nhật form như người dùng chọn lại) và trả nhãn các ô bị đổi — màn gọi BÁO người dùng, cuộn tới ô
  /// đầu tiên, rồi DỪNG lưu để họ chọn lại; không lưu im lặng (#25875). KHÔNG lọc lúc dựng / khi schema về: ô cố định (loại
  /// khách, khu vực, tuyến) và danh mục chưa tải lúc ngoại tuyến có danh sách TẠM — lọc ở đó là xoá oan giá trị nháp hợp lệ.
  ///
  /// Không xét: ô ẩn theo điều kiện (không gửi — tính lại sau mỗi lần bỏ, vì bỏ một ô có thể ẩn ô sau), ô chỉ đọc (không sửa
  /// được), ô lấy lựa chọn từ DANH MỤC (`catalog` — server thu hẹp theo người, giá trị ngoài danh sách đang thấy vẫn có thể
  /// hợp lệ), bảng lặp (cột chỉ đọc / danh mục trong dòng chưa có luật — ghi nợ). Ô «Ẩn trên app» VẪN gửi ⇒ bỏ âm thầm (người
  /// dùng không thấy để chọn lại). Rỗng = không có gì phải báo.
  List<String> dropRemovedOptionsBeforeSave() {
    final doiMa = <String>{};
    // Lặp tới khi không còn gì đổi: bỏ một ô có thể làm HIỆN một ô đứng trước nó (điều kiện hiển thị). Mỗi vòng bỏ ít nhất
    // một ô (ô đã bỏ không còn lựa chọn lạ) ⇒ tối đa số ô vòng.
    for (var vong = 0; vong < widget.fields.length; vong++) {
      var doi = false;
      for (final f in widget.fields) {
        if (f.kind != 'dynamic' || f.allowOther || f.isReadOnly || f.catalog != null) continue;
        if (hiddenFieldCodes.contains(f.code)) continue;
        final v = _formData[f.code];
        if (!_hasRemovedOption(f, v)) continue;
        updateFieldValue(f.code, withoutRemovedOptions(f, v));
        doiMa.add(f.code);
        doi = true;
      }
      if (!doi) break;
    }
    // Báo theo trạng thái CUỐI (ô bị ẩn sau đó / «Ẩn trên app» chưa hiện lại thì người dùng không thấy — bỏ âm thầm), xếp theo
    // thứ tự trên màn; cuộn tới ô đầu tiên.
    final an = hiddenFieldCodes;
    final bao = [
      for (final f in widget.fields)
        if (doiMa.contains(f.code) && !an.contains(f.code) && !(f.hiddenOnApp && !_hienLai.contains(f.code))) f,
    ];
    if (bao.isNotEmpty) focusField(bao.first.code);
    return [for (final f in bao) f.label];
  }

  /// [value] của ô chọn một / nhiều [field] có lựa chọn ngoài danh sách (danh sách RỖNG = admin gỡ hết) — CÙNG luật
  /// [ChoiceOther] mà [withoutRemovedOptions] dùng để bỏ (một nguồn sự thật: phát hiện ⇔ bỏ được).
  static bool _hasRemovedOption(DynamicFormField field, dynamic value) {
    if (value == null ||
        (field.type != DynamicFormFieldType.singleChoice && field.type != DynamicFormFieldType.multipleChoice)) {
      return false;
    }
    final opts = field.options.map((o) => o.value);
    return value is List ? ChoiceOther.foreignMulti(value, opts) != null : ChoiceOther.foreignSingle(value, opts) != null;
  }

  /// Giá trị ô chọn một / nhiều [field] bỏ lựa chọn ngoài danh sách (ô chọn nhiều: giữ các lựa chọn còn trong danh sách,
  /// theo thứ tự). Không đổi gì ⇒ trả CHÍNH giá trị cũ. Ô loại khác ⇒ nguyên.
  static dynamic withoutRemovedOptions(DynamicFormField field, dynamic value) {
    if (value == null ||
        (field.type != DynamicFormFieldType.singleChoice && field.type != DynamicFormFieldType.multipleChoice)) {
      return value;
    }
    final opts = field.options.map((o) => o.value).toList();
    if (value is List) {
      final kept = ChoiceOther.composeMulti<dynamic>(value, opts, null);
      return kept.length == value.length ? value : kept;
    }
    return ChoiceOther.foreignSingle(value, opts) != null ? null : value;
  }

  bool _allowsOther(DynamicFormField field) =>
      field.allowOther &&
      (field.type == DynamicFormFieldType.singleChoice || field.type == DynamicFormFieldType.multipleChoice);

  /// «Khác…» của ô chọn: `''` = vừa chọn (ô chọn một bỏ lựa chọn cũ, chờ gõ), chuỗi = đang gõ (ghi THẲNG làm giá trị;
  /// ô chọn nhiều: thêm sau các lựa chọn đã tích), `null` = bỏ «Khác…» (ô chọn nhiều bỏ chuỗi gõ tay; ô chọn một do
  /// lựa chọn mới ghi đè).
  void _updateOther(DynamicFormField field, String? text) {
    setState(() {
      if (text == null) {
        _otherText.remove(field.code);
      } else {
        _otherText[field.code] = text;
      }
    });
    if (field.type == DynamicFormFieldType.multipleChoice) {
      final current = _formData[field.code];
      updateFieldValue(
        field.code,
        ChoiceOther.composeMulti<dynamic>(
          current is List ? current : const [],
          field.options.map((o) => o.value),
          text,
          optionLabels: field.options.map((o) => o.label),
        ),
      );
    } else if (text != null) {
      updateFieldValue(field.code, text.isEmpty ? null : text);
    }
  }

  /// Điền địa chỉ tra từ vị trí bản đồ vào `address` khi ô đang trống hoặc vẫn là địa chỉ tự điền lần trước (lấy lại vị
  /// trí thì địa chỉ đi theo); người dùng đã gõ / sửa thì giữ nguyên.
  void _fillAddressFromMap(String? newAddress) {
    if (newAddress == null) return;
    final current = _formData['address']?.toString().trim() ?? '';
    // '' = bản đồ lấy toạ độ MỚI lúc mất mạng (không tra được địa chỉ): bỏ địa chỉ TỰ ĐIỀN của toạ độ cũ — địa chỉ người
    // dùng tự gõ thì giữ.
    if (newAddress.trim().isEmpty) {
      if (_autoAddress != null && current == _autoAddress) {
        _autoAddress = null;
        updateFieldValue('address', '');
      }
      return;
    }
    if (current.isEmpty || current == _autoAddress) {
      _autoAddress = newAddress.trim();
      updateFieldValue('address', _autoAddress);
    }
  }

  /// Ô Tỉnh/Xã (#24072) và Tỉnh cũ/Huyện cũ: đổi tỉnh ⇒ BỎ giá trị mọi ô con lọc theo ô tỉnh này (xã/huyện cũ không còn
  /// thuộc tỉnh mới — server cũng từ chối cặp lệch). Chọn lại đúng tỉnh cũ thì không bỏ.
  void _updateGeo(DynamicFormField field, int? id) {
    final truoc = GeoSelectFieldWidget.idOf(_formData[field.code]);
    updateFieldValue(field.code, id);
    final laTinh = field.type == DynamicFormFieldType.geoProvince || field.type == DynamicFormFieldType.geoOldProvince;
    if (laTinh && truoc != id) {
      for (final f in widget.fields) {
        if (f.dependsOn == field.code && _formData[f.code] != null) updateFieldValue(f.code, null);
      }
    }
  }

  /// Mã các ô đang ẩn theo `show_if` (xem [DynamicFormBuilder.hiddenFieldsOf]) — điều kiện đọc được kết quả ô công thức.
  Set<String> get hiddenFieldCodes => _hiddenWith(formulaValues);

  Set<String> _hiddenWith(Map<String, num?> formulas) {
    final f = widget.hiddenFieldsOf;
    if (f == null) return const <String>{};
    return f(Map<String, dynamic>.unmodifiable(formulas.isEmpty ? _formData : {..._formData, ...formulas}));
  }

  /// Ô «Ẩn trên app» đã phải HIỆN RA vì bắt buộc mà trống lúc Lưu ([validate]) — giữ hiện suốt phiên để không biến mất khi gõ.
  final Set<String> _hienLai = {};

  /// Giá trị RỖNG (null, chuỗi trắng, danh sách/map rỗng) — cùng nghĩa «trống» của lỗi bắt buộc.
  static bool _rong(dynamic v) =>
      v == null ||
      (v is String && v.trim().isEmpty) ||
      (v is List && v.isEmpty) ||
      (v is Map && (v.isEmpty || (v.containsKey('counts') && v.containsKey('photos') && !displayMatrixHasData(v))));

  /// Mã ô đang bắt buộc theo điều kiện ([DynamicFormBuilder.requiredFieldsOf]) trên dữ liệu đang nhập + ô công thức.
  Set<String> _requiredIfWith(Map<String, num?> formulas) {
    final f = widget.requiredFieldsOf;
    if (f == null) return const <String>{};
    return f(Map<String, dynamic>.unmodifiable(formulas.isEmpty ? _formData : {..._formData, ...formulas}));
  }

  /// Danh sách ô với bắt buộc HIỆU LỰC: ô bắt buộc theo điều kiện ([DynamicFormBuilder.requiredFieldsOf]) mang
  /// `isRequired = true` — một chỗ cho cả vẽ lẫn kiểm.
  List<DynamicFormField> _effectiveFields(Map<String, num?> formulas) {
    final req = _requiredIfWith(formulas);
    if (req.isEmpty) return widget.fields;
    return [for (final x in widget.fields) req.contains(x.code) && !x.isRequired ? x.copyWith(isRequired: true) : x];
  }

  /// Kết quả các ô công thức (số đã làm tròn theo `decimals`, `null` = rỗng) — tính ĐÚNG như server sẽ lưu: nền
  /// [DynamicFormBuilder.formulaBaseData] + ô trên form, NHƯNG ô ĐANG ẨN lấy giá trị BAN ĐẦU ([DynamicFormBuilder.initialData] — màn sửa:
  /// giá trị đã lưu; tạo mới: không có) thay cho giá trị đang gõ — ô ẩn không được gửi ([_visibleFormData]) nên server giữ/tính với giá
  /// trị đã lưu của nó. Tập ẩn lại phụ thuộc kết quả công thức ⇒ lặp tới khi ổn định (trần 5 lượt), như web (#24605).
  Map<String, num?> get formulaValues {
    final configs = <String, FormulaConfig>{
      for (final f in widget.fields)
        if (f.type == DynamicFormFieldType.formula && f.formula != null) f.code: f.formula!,
    };
    if (configs.isEmpty) return const {};
    final nen = widget.formulaBaseData;
    var kq = FormulaEvaluator.computeAll(configs, {...nen, ..._formData});
    if (widget.hiddenFieldsOf == null) return kq;
    for (var i = 0; i < 5; i++) {
      final an = _hiddenWith(kq);
      if (an.isEmpty) break;
      final banDau = widget.initialData;
      final guiDi = Map<String, dynamic>.from(_formData)..removeWhere((k, _) => an.contains(k));
      for (final k in an) {
        if (banDau.containsKey(k)) guiDi[k] = banDau[k];
      }
      final tiep = FormulaEvaluator.computeAll(configs, {...nen, ...guiDi});
      if (mapEquals(tiep, kq)) break;
      kq = tiep;
    }
    return kq;
  }

  /// Dữ liệu form BỎ các ô đang ẩn và ô công thức (server tự tính lại) — thứ được gửi đi.
  Map<String, dynamic> _visibleFormData() {
    final hidden = hiddenFieldCodes;
    final congThuc = {for (final f in widget.fields) if (f.type == DynamicFormFieldType.formula) f.code};
    final out = Map<String, dynamic>.from(_formData)..removeWhere((k, _) => hidden.contains(k) || congThuc.contains(k));
    // Ô ma trận chỉ mang `custom` (thêm thẻ / cột mà chưa nhập gì) là ô rỗng — gửi `null` như khi xoá hết số.
    for (final f in widget.fields.where((f) => f.type == DynamicFormFieldType.displayMatrix)) {
      // Ô ma trận CHỈ ĐỌC không gửi (#25612) — server giữ số đang lưu; gửi bản trong máy (có thể cũ) là đè số mới.
      if (f.isReadOnly) {
        out.remove(f.code);
        continue;
      }
      if (out[f.code] != null && !displayMatrixHasData(out[f.code])) out[f.code] = null;
    }
    // Nhóm trường lặp: bỏ dòng không điền gì (bấm nhầm "+ Thêm"). Không bỏ dòng nào ⇒ giữ nguyên tham chiếu (màn sửa so
    // tham chiếu để biết ô có đổi không).
    for (final f in widget.fields.where((f) => f.type == DynamicFormFieldType.repeatGroup)) {
      final v = out[f.code];
      final spec = RepeatGroupSpec.fromCustomerSchema(f.group);
      if (v is! List || spec == null) continue;
      // Nhóm không đổi so với đang lưu ⇒ để nguyên (dòng server đang giữ không bị âm thầm xoá ở lượt sửa ô khác).
      if (widget.editing && RepeatGroupSpec.sameRows(v, widget.savedData[f.code])) continue;
      final rows = RepeatGroupSpec.rowsOf(v);
      final gon = spec.pruneEmpty(rows);
      // Ô SĐT của dòng gửi số đã chuẩn hoá (ô còn y giá trị đang lưu để nguyên).
      final chuan = spec.normalizePhones(gon, saved: widget.editing ? widget.savedData[f.code] : null);
      if (gon.length != rows.length || !identical(chuan, gon)) out[f.code] = chuan;
    }
    // Ô số điện thoại: gửi số ĐÃ chuẩn hoá (chỉ chữ số, +84 → 0) như server lưu. Màn sửa: giá trị còn y như đang lưu thì
    // để nguyên (không biến ô không đụng tới thành "đã đổi").
    for (final f in widget.fields.where((f) => f.type == DynamicFormFieldType.phone)) {
      final v = out[f.code];
      if (v == null || _phoneUnchanged(f.code, v)) continue;
      out[f.code] = PhoneUtils.normalize(v.toString());
    }
    return out;
  }

  /// Màn sửa: ô số điện thoại còn đúng giá trị đang lưu — không kiểm, không chuẩn hoá (màn sửa không gửi ô không đổi).
  bool _phoneUnchanged(String code, dynamic value) =>
      widget.editing && widget.savedData.containsKey(code) && '${widget.savedData[code]}' == '$value';

  /// Ô [code] là NHÓM TRƯỜNG LẶP — màn sửa so nhóm theo NỘI DUNG ([RepeatGroupSpec.sameRows]), không theo tham chiếu.
  bool isRepeatGroup(String code) =>
      widget.fields.any((f) => f.code == code && f.type == DynamicFormFieldType.repeatGroup);

  /// Mã các ô mang giá trị MẶC ĐỊNH theo loại ô (không có trong dữ liệu nạp vào, không có giá trị điền sẵn) mà người dùng
  /// chưa đụng tới.
  final Set<String> _untouchedDefaults = {};

  /// Ô [code] đang giữ giá trị mặc định THEO LOẠI ô (ô có/không = `false`, chọn nhiều = `[]`, số sao) chứ không phải giá trị
  /// người dùng chọn — màn sửa không gửi nó: bản ghi chưa có ô này mà gửi mặc định là ghi đè "chưa nhập" thành `false`.
  bool isUntouchedDefault(String code) => _untouchedDefaults.contains(code);

  void updateFieldValue(String code, dynamic value) {
    _untouchedDefaults.remove(code);
    final batBuocTruoc = widget.requiredFieldsOf == null ? const <String>{} : _requiredIfWith(formulaValues);
    setState(() {
      _formData[code] = value;
      // Clear error for this field
      if (_errors.containsKey(code)) {
        _errors[code] = null;
      }
      // Ô vừa THÔI bắt buộc theo điều kiện: gỡ lỗi «… là bắt buộc» đang treo, kẻo chữ đỏ còn khi dấu * đã mất. Chỉ ô KHÔNG bắt
      // buộc tĩnh và đang RỖNG — lỗi treo ở đó chắc chắn là lỗi trống, không gỡ nhầm lỗi độ dài/định dạng.
      if (batBuocTruoc.isNotEmpty) {
        for (final c in batBuocTruoc.difference(_requiredIfWith(formulaValues))) {
          final f = widget.fields.where((x) => x.code == c).firstOrNull;
          if (f != null && !f.isRequired && _rong(_formData[c]) && _errors.containsKey(c)) {
            _errors[c] = null;
          }
        }
      }
    });
    widget.onChanged?.call(Map<String, dynamic>.from(_formData));
  }

  /// Focus vào trường dữ liệu cụ thể và cuộn màn hình đến vị trí trường đó
  void focusField(String code) {
    var targetCode = code;
    // Map alias nếu có (ví dụ lng dùng chung widget với lat, photo alias)
    if (targetCode == 'lng' && !_fieldKeys.containsKey('lng') && _fieldKeys.containsKey('lat')) {
      targetCode = 'lat';
    } else if (targetCode == 'photo' && !_fieldKeys.containsKey('photo') && _fieldKeys.containsKey('photo_file_id')) {
      targetCode = 'photo_file_id';
    } else if (targetCode == 'photo_file_id' && !_fieldKeys.containsKey('photo_file_id') && _fieldKeys.containsKey('photo')) {
      targetCode = 'photo';
    }

    // Ô MA TRẬN (20/11/2026): câu báo nằm CUỐI ô (dưới bảng + các ô ảnh), ô thường cao hơn màn hình ⇒ cuộn tới CHÍNH dòng
    // lỗi, đặt thấp trên màn để ô ảnh ngay trên nó cũng hiện; KHÔNG giành focus (focus vào bảng kéo màn về đầu ô, bật bàn phím).
    final loiMaTran = _matrixErrorKeys[targetCode];

    // 1. Request focus trên FocusNode nếu trường hỗ trợ input
    final node = _fieldFocusNodes[targetCode];
    if (loiMaTran == null && node != null && node.canRequestFocus) {
      node.requestFocus();
    }

    // 2. Cuộn viewport tới widget của trường đó (ô ma trận: tới dòng lỗi)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final loi = loiMaTran?.currentContext;
      final targetContext = loi ?? _fieldKeys[targetCode]?.currentContext;
      if (targetContext != null && targetContext.mounted) {
        Scrollable.ensureVisible(
          targetContext,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeInOutCubic,
          alignment: loi != null ? 0.75 : 0.15,
        );
      }
    });
  }

  /// Kiểm tra tính hợp lệ toàn bộ form (Validate)
  /// Nếu [focusFirstError] = true (mặc định), tự động focus và cuộn đến trường lỗi đầu tiên
  bool validate({bool focusFirstError = true}) {
    bool isValid = true;
    final newErrors = <String, String?>{};
    String? firstInvalidCode;
    final formulas = formulaValues;
    final hidden = _hiddenWith(formulas);

    for (final field in _effectiveFields(formulas)) {
      // Ô đang ẩn theo `show_if` được MIỄN mọi phép kiểm (kể cả bắt buộc); ô công thức chỉ đọc, không kiểm.
      if (hidden.contains(field.code) || field.type == DynamicFormFieldType.formula || field.isDisplayOnly) continue;
      final value = _formData[field.code];
      // Ảnh vừa chụp còn đang đóng dấu ⇒ chưa có trong giá trị ô; lưu ngay là mất ảnh đó.
      if (_photosBusy.any((k) => k == field.code || k.startsWith('${field.code}::'))) {
        newErrors[field.code] = '${field.label}: ảnh đang xử lý, vui lòng chờ vài giây rồi lưu lại.';
        isValid = false;
        firstInvalidCode ??= field.code;
        continue;
      }
      // «Ẩn trên app (vẫn gửi dữ liệu)»: nhân viên không thấy ô nên không kiểm (server kiểm) — TRỪ ô đang bắt buộc mà nguồn tự
      // điền không ra giá trị: HIỆN ô ra (giữ hiện suốt phiên) và kiểm như ô thường, không để một ô vô hình chặn Lưu.
      if (field.hiddenOnApp && !_hienLai.contains(field.code)) {
        if (!(field.isRequired && _rong(value))) continue;
        _hienLai.add(field.code);
      }

      // 0. Ô có phép kiểm riêng (màn gọi cung cấp) — thay cho kiểm "bắt buộc" mặc định.
      final kiemRieng = widget.customValidators?[field.code];
      if (kiemRieng != null) {
        final loi = kiemRieng(field, value);
        if (loi != null) {
          newErrors[field.code] = loi;
          isValid = false;
          firstInvalidCode ??= field.code;
        }
        continue;
      }

      // Nhóm trường lặp — TRƯỚC phép kiểm bắt buộc chung: số dòng + ô con bắt buộc của từng dòng (cùng luật server). Dòng
      // không điền gì bị bỏ. Màn sửa mà nhóm TRÙNG giá trị đang lưu ⇒ không kiểm: màn sửa không gửi ô không đổi, server cũng
      // không kiểm (PATCH) — admin vừa siết luật nhóm không được chặn người chỉ sửa số điện thoại.
      if (field.type == DynamicFormFieldType.repeatGroup) {
        final spec = RepeatGroupSpec.fromCustomerSchema(field.group);
        if (spec == null) continue;
        // Kiểm trên bản đã bỏ dòng trống — KHÔNG ghi ngược [_formData] (thẻ trống vừa thêm sẽ biến mất); bản gửi đi bỏ ở
        // [_visibleFormData].
        // Nhóm chỉ đọc: không thêm/xoá được thẻ ⇒ không đòi số dòng (server cũng miễn ô chỉ đọc).
        if (field.isReadOnly) continue;
        final gon = spec.pruneEmpty(RepeatGroupSpec.rowsOf(value));
        // So bản ĐÃ bỏ dòng trống — đúng bản sẽ gửi: thẻ trống bấm nhầm không biến nhóm thành "đã đổi".
        if (widget.editing && RepeatGroupSpec.sameRows(gon, widget.savedData[field.code])) continue;
        final loi = spec.validate(
          gon,
          label: field.label,
          isRequired: field.isRequired,
          saved: widget.editing ? widget.savedData[field.code] : null,
        );
        if (loi != null) {
          newErrors[field.code] = loi;
          isValid = false;
          firstInvalidCode ??= field.code;
        }
        continue;
      }

      // Ô cho nhập «Khác…»: đã chọn «Khác…» mà chưa gõ (ô bắt buộc) / quá trần ⇒ lỗi; ô chọn nhiều giữ tối đa MỘT
      // chuỗi gõ tay (server từ chối nhiều hơn).
      if (_allowsOther(field)) {
        final other = _otherText[field.code];
        final loi = ChoiceOther.validate(active: other != null, required: field.isRequired, other: other);
        if (loi != null) {
          newErrors[field.code] = loi;
          isValid = false;
          firstInvalidCode ??= field.code;
          continue;
        }
        if (value is List) {
          _formData[field.code] = ChoiceOther.composeMulti<dynamic>(
            value,
            field.options.map((o) => o.value),
            other,
            optionLabels: field.options.map((o) => o.label),
          );
        }
      }

      // 1. Kiểm tra bắt buộc nhập (Required check)
      if (field.isRequired) {
        if (value == null || (field.type == DynamicFormFieldType.displayMatrix && !displayMatrixHasData(value))) {
          newErrors[field.code] = '${field.label} là bắt buộc';
          isValid = false;
          firstInvalidCode ??= field.code;
          continue;
        }
        if (value is String && value.trim().isEmpty) {
          newErrors[field.code] = '${field.label} không được để trống';
          isValid = false;
          firstInvalidCode ??= field.code;
          continue;
        }
        if (value is List && value.isEmpty) {
          newErrors[field.code] = 'Vui lòng chọn ít nhất 1 ${field.label.toLowerCase()}';
          isValid = false;
          firstInvalidCode ??= field.code;
          continue;
        }
      }

      // Ô số điện thoại: chuẩn hoá rồi kiểm dạng số VN (cùng luật server — [PhoneUtils]); trống thì phép kiểm bắt buộc ở trên lo.
      if (field.type == DynamicFormFieldType.phone && !_phoneUnchanged(field.code, value)) {
        final loi = PhoneUtils.validate(value);
        if (loi != null) {
          newErrors[field.code] = loi;
          isValid = false;
          firstInvalidCode ??= field.code;
          continue;
        }
      }

      // Ô ma trận trưng bày: luật số + ảnh theo loại (cùng luật server).
      // Ô ma trận trùng giá trị đang lưu ([DynamicFormBuilder.savedData]) không gửi đi ⇒ không kiểm (C3) — trừ ô đếm gõ sai
      // dạng (số bị gỡ khỏi giá trị nên giá trị trông như chưa đổi).
      if (field.type == DynamicFormFieldType.displayMatrix) {
        // Ô chỉ đọc không gửi đi ⇒ không kiểm (#25612).
        if (field.isReadOnly) continue;
        if (value != null &&
            _matrixInvalid[field.code] != true &&
            DisplayMatrixFieldWidget.sameValue(value, widget.savedData[field.code])) {
          continue;
        }
        final loi = _matrixError(field, value);
        if (loi != null) {
          newErrors[field.code] = loi;
          isValid = false;
          firstInvalidCode ??= field.code;
        }
        continue;
      }

      // 2. Kiểm tra trường Vị trí GPS / Địa chỉ
      if (field.type == DynamicFormFieldType.location) {
        // Chỉ CỘT CỨNG địa chỉ (mã cố định) được bỏ toạ độ; ô động loại `location` luôn cần toạ độ như server đòi — không
        // đoán theo nhãn/mã (05/11/2026).
        final isPureAddress = (field.code == 'address' || field.code == 'delivery_address') && !field.isCoordsField;

        if (value is Map) {
          final latVal = value['lat'];
          final lngVal = value['lng'];
          final addrVal = value['address']?.toString();

          if (isPureAddress) {
            // Đối với field địa chỉ trong form động: luôn cho phép nhập/sửa địa chỉ mà không bắt buộc toạ độ GPS
            if (field.isRequired && (addrVal == null || addrVal.trim().isEmpty)) {
              newErrors[field.code] = '${field.label} không được để trống.';
              isValid = false;
              firstInvalidCode ??= field.code;
              continue;
            }
          } else {
            // Đối với trường toạ độ GPS
            if (field.isRequired && (latVal == null || lngVal == null)) {
              if (addrVal != null && addrVal.trim().isNotEmpty) {
                newErrors[field.code] = '${field.label} cần có toạ độ GPS — bấm "Lấy vị trí".';
              } else {
                newErrors[field.code] = '${field.label} không được để trống.';
              }
              isValid = false;
              firstInvalidCode ??= field.code;
              continue;
            } else if (!field.isRequired && (latVal == null || lngVal == null) && addrVal != null && addrVal.trim().isNotEmpty) {
              newErrors[field.code] = '${field.label} cần có toạ độ GPS — bấm "Lấy vị trí".';
              isValid = false;
              firstInvalidCode ??= field.code;
              continue;
            }
          }

          if (latVal != null && lngVal != null) {
            final numLat = latVal is num ? latVal : double.tryParse(latVal.toString());
            final numLng = lngVal is num ? lngVal : double.tryParse(lngVal.toString());
            if (numLat == null || numLng == null || numLat < -90 || numLat > 90 || numLng < -180 || numLng > 180) {
              newErrors[field.code] = '${field.label} có giá trị không hợp lệ.';
              isValid = false;
              firstInvalidCode ??= field.code;
              continue;
            }
          }
        } else if (field.isRequired) {
          newErrors[field.code] = '${field.label} không được để trống.';
          isValid = false;
          firstInvalidCode ??= field.code;
          continue;
        }
      }

      // 3. Kiểm tra giới hạn số (Min/Max check)
      if (field.type == DynamicFormFieldType.number && !field.isReadOnly && NumberText.isMalformed(value)) {
        newErrors[field.code] = '${field.label} ${NumberText.malformedError}';
        isValid = false;
        firstInvalidCode ??= field.code;
        continue;
      }
      if (field.type == DynamicFormFieldType.number && value is num) {
        if (field.min != null && value < field.min!) {
          newErrors[field.code] = 'Giá trị phải lớn hơn hoặc bằng ${field.min}';
          isValid = false;
          firstInvalidCode ??= field.code;
          continue;
        }
        if (field.max != null && value > field.max!) {
          newErrors[field.code] = 'Giá trị phải nhỏ hơn hoặc bằng ${field.max}';
          isValid = false;
          firstInvalidCode ??= field.code;
          continue;
        }
      }
    }

    setState(() {
      _errors.clear();
      _errors.addAll(newErrors);
    });

    _firstInvalidCode = firstInvalidCode;
    if (!isValid && focusFirstError && firstInvalidCode != null) {
      focusField(firstInvalidCode);
    }

    return isValid;
  }

  String? _firstInvalidCode;

  /// Câu lỗi của ô lỗi ĐẦU TIÊN ở lần [validate] gần nhất — để màn chứa báo đúng lý do (thiếu ảnh ma trận, chưa đủ số thương
  /// hiệu…) thay vì câu chung "điền trường bắt buộc"; `null` khi hợp lệ.
  String? get firstErrorMessage => _firstInvalidCode == null ? null : _errors[_firstInvalidCode!];

  /// Lấy toàn bộ dữ liệu form hiện tại
  Map<String, dynamic> getFormData() {
    return _visibleFormData();
  }

  Future<void> _handleSubmit() async {
    if (validate()) {
      if (widget.onSubmit != null) {
        await widget.onSubmit!(_visibleFormData());
      }
    } else {
      AppSnackBar.showInvalid(context, 'Vui lòng hoàn thành các trường thông tin bắt buộc (*).');
    }
  }

  bool _isDynamicSection(String title) {
    final lower = title.toLowerCase().trim();
    return lower.contains('mở rộng') ||
        lower.contains('động') ||
        lower.contains('dynamic') ||
        lower.isEmpty;
  }

  /// Khúc chỉ gồm ô toạ độ (coords / lat / lng) — ô trình bày (dòng mô tả, ghi chú) không tính; phải có ít nhất một ô toạ độ.
  bool _onlyCoords(List<DynamicFormField> fs) {
    final nhap = fs.where((f) => !f.isDisplayOnly);
    return nhap.isNotEmpty && nhap.every((f) => f.isCoordsField || f.code == 'lat' || f.code == 'lng');
  }

  bool _isLocationSection(String title) {
    final lower = title.toLowerCase().trim();
    return lower.contains('vị trí') ||
        lower.contains('toạ độ') ||
        lower.contains('tọa độ') ||
        lower == 'coords';
  }

  @override
  Widget build(BuildContext context) {
    // Phân nhóm các trường theo Section (nếu có) — bỏ các ô đang ẩn theo `show_if`
    _formulaValuesCache = formulaValues;
    final hidden = _hiddenWith(_formulaValuesCache);
    // Mục theo cấu hình (danh tính [DynamicFormField.sectionKey], không thì tên mục) KHÔNG còn ô nhập nào được vẽ (kể cả
    // bản đồ) ⇒ bỏ luôn ô trình bày của mục (mô tả, tiêu đề con, ghi chú) — không vẽ khung chỉ có chữ trình bày.
    String mucCua(DynamicFormField f) => f.sectionKey != null ? 'h:${f.sectionKey}' : 's:${f.section ?? 'Thông tin chung'}';
    // Ô «Ẩn trên app (vẫn gửi dữ liệu)» không vẽ — giá trị của nó (điền sẵn / đang lưu) đã nằm trong [_formData] từ lúc khởi tạo
    // nên vẫn gửi đi.
    final dangHien = _effectiveFields(_formulaValuesCache)
        .where((f) => !hidden.contains(f.code) && (!f.hiddenOnApp || _hienLai.contains(f.code)))
        .toList();
    final mucCoNhap = {for (final f in dangHien) if (!f.isDisplayOnly) mucCua(f)};

    // Chia khúc theo thứ tự cấu hình. Khoá khúc = danh tính mục; bản đồ (coords) luôn là khúc riêng.
    final sections = <({String key, String title, List<DynamicFormField> fields})>[];
    for (final field in dangHien) {
      if (field.isDisplayOnly && !mucCoNhap.contains(mucCua(field))) continue;
      final key = field.isCoordsField ? 'coords' : mucCua(field);
      final title = field.isCoordsField ? 'Vị trí trên bản đồ' : (field.section ?? 'Thông tin chung');
      final khoi = widget.keepFieldOrder
          ? (sections.isNotEmpty && sections.last.key == key ? sections.last : null)
          : sections.where((e) => e.key == key).firstOrNull;
      if (khoi != null) {
        khoi.fields.add(field);
      } else {
        sections.add((key: key, title: title, fields: [field]));
      }
    }

    var sectionIndex = 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...sections.indexed.map((cap) {
          final secEntry = cap.$2;
          final sectionTitle = secEntry.title;
          final sectionFields = secEntry.fields;
          // Mục mở bởi tiêu đề của cấu hình: KHÔNG đoán kiểu mục theo chữ trong tên.
          final theoTieuDe = sectionFields.any((f) => f.sectionKey != null && !f.isCoordsField);
          // keepFieldOrder: mục bị bản đồ (hoặc khối khác) chia đôi — phần sau vẫn trong khung nhưng KHÔNG lặp tiêu đề
          // (so theo DANH TÍNH mục, không theo tên).
          final noiTiep = sections.take(cap.$1).any((e) => e.key == secEntry.key);

          // Thông tin mở rộng (động) chưa gán tiêu đề mục riêng: ẩn tiêu đề, chỉ bọc thẻ trắng gọn.
          if (!theoTieuDe && _isDynamicSection(sectionTitle)) {
            return FormSectionCard(
              children: _buildSectionFieldWidgets(sectionFields),
            );
          }

          // Khối vị trí / toạ độ trên bản đồ: dùng FormSectionCard kèm badge thứ tự và nhãn 'Có thể sửa' (khi không bắt buộc).
          if ((!theoTieuDe && _isLocationSection(sectionTitle)) || _onlyCoords(sectionFields)) {
            final isCoordsRequired = sectionFields.any((f) => f.isRequired);
            final locTitle =
                sectionTitle.toLowerCase().contains('vị trí') ? sectionTitle : 'Vị trí trên bản đồ';
            return FormSectionCard(
              title: locTitle,
              badgeText: FormSectionCard.badgeFor(locTitle, sectionIndex++),
              trailingTag: isCoordsRequired ? null : 'Có thể sửa',
              children: _buildSectionFieldWidgets(sectionFields),
            );
          }

          // Mục thường: dùng thẻ mục chung (không lặp tiêu đề khi là phần nối tiếp sau bản đồ).
          return FormSectionCard(
            title: noiTiep ? null : sectionTitle,
            badgeText: noiTiep ? null : FormSectionCard.badgeFor(sectionTitle, sectionIndex++),
            children: _buildSectionFieldWidgets(sectionFields),
          );
        }),

        if (widget.submitButtonText != null) ...[
          const SizedBox(height: 8),
          AppButton(
            text: widget.submitButtonText!,
            isLoading: widget.isSubmitting,
            icon: Icons.check_circle_outline_rounded,
            width: double.infinity,
            height: 48,
            onPressed: _handleSubmit,
          ),
          const SizedBox(height: 16),
        ],
      ],
    );
  }

  List<Widget> _buildSectionFieldWidgets(List<DynamicFormField> sectionFields) {
    // Ô sau một tiêu đề con (cấp 2) tới tiêu đề kế tiếp (mọi cấp) / hết mục: vẽ thụt vào trong khung riêng.
    final widgets = <({int? headingLevel, Widget child})>[];
    final hasLat = sectionFields.any((f) => f.code == 'lat');
    final hasLng = sectionFields.any((f) => f.code == 'lng');

    for (int i = 0; i < sectionFields.length; i++) {
      final field = sectionFields[i];

      // Nếu gặp trường lat (và có lng đi cùng hoặc lat đơn lẻ) -> Dựng DynamicGpsCoordinatesWidget
      if (field.code == 'lat') {
        final lngField = hasLng ? sectionFields.firstWhere((f) => f.code == 'lng') : null;
        final latVal = _formData['lat'] is num
            ? _formData['lat'] as num
            : num.tryParse(_formData['lat']?.toString() ?? '');
        final lngVal = _formData['lng'] is num
            ? _formData['lng'] as num
            : num.tryParse(_formData['lng']?.toString() ?? '');
        final errText = _errors['lat'] ?? _errors['lng'];

        widgets.add((
          headingLevel: null,
          child: KeyedSubtree(
            key: _getFieldKey('lat'),
            child: DynamicGpsCoordinatesWidget(
              latField: field,
              lngField: lngField,
              lat: latVal,
              lng: lngVal,
              errorText: errText,
              onCoordinatesChanged: (newLat, newLng) {
                updateFieldValue('lat', newLat);
                if (hasLng) {
                  updateFieldValue('lng', newLng);
                }
              },
            ),
          ),
        ));
        continue;
      }

      // Nếu gặp trường lng mà đã có trường lat đi cùng -> Đã được vẽ chung trong GpsCoordinatesWidget
      if (field.code == 'lng' && hasLat) {
        continue;
      }

      // Nếu chỉ có lng đơn lẻ mà không có lat
      if (field.code == 'lng' && !hasLat) {
        final lngVal = _formData['lng'] is num
            ? _formData['lng'] as num
            : num.tryParse(_formData['lng']?.toString() ?? '');
        final errText = _errors['lng'];

        widgets.add((
          headingLevel: null,
          child: KeyedSubtree(
            key: _getFieldKey('lng'),
            child: DynamicGpsCoordinatesWidget(
              lngField: field,
              lat: null,
              lng: lngVal,
              errorText: errText,
              onCoordinatesChanged: (newLat, newLng) {
                updateFieldValue('lng', newLng);
              },
            ),
          ),
        ));
        continue;
      }

      // Các trường thông thường khác
      widgets.add((
        headingLevel: field.type == DynamicFormFieldType.heading && !field.isSectionDescription ? field.level : null,
        child: KeyedSubtree(
          key: _getFieldKey(field.code),
          child: _buildFieldWidget(field),
        ),
      ));
    }

    return groupUnderSubheadings(widgets);
  }

  /// Ô ma trận đang có ô đếm gõ sai dạng — [validate] chặn (không lặng lẽ bỏ số khỏi tổng).
  final Map<String, bool> _matrixInvalid = {};

  /// Ô ảnh đang chụp / đóng dấu (mã ô, ô ma trận: `mã::loại`) — [validate] chặn Lưu.
  final Set<String> _photosBusy = {};

  void _setPhotoBusy(String code, bool busy) {
    busy ? _photosBusy.add(code) : _photosBusy.remove(code);
    if (busy || !mounted) return;
    // Xong thì gỡ câu «đang xử lý» còn treo.
    final base = code.split('::').first;
    if (_errors[base]?.contains('ảnh đang xử lý') ?? false) setState(() => _errors[base] = null);
  }

  /// Ô MA TRẬN TRƯNG BÀY (#24773) ở form điểm bán: thẻ theo thương hiệu + ảnh theo loại (bộ chụp ảnh của form điểm bán,
  /// chỉ máy ảnh). Giá trị `{counts, photos}`; ảnh là đường dẫn máy / token — màn gửi đổi ra token trước khi lưu.
  Widget _buildDisplayMatrix(DynamicFormField field, dynamic value, String? errorText) {
    final base = DisplayMatrixConfig.fromConfig({'matrix': field.matrix});
    // Mục GÕ TAY (đợt 2): khoá `custom` của bản đang nhập hoặc mục `custom: true` của `snapshot` giá trị đang lưu.
    final custom = DisplayMatrixCustom.fromValue(value);
    final cfg = base.withCustom(custom);
    // Chỉ loại ĐANG hỏi và còn nhận ảnh (max > 0): ảnh của loại đã thôi chụp không có ô để xoá, gửi lại thì server từ chối.
    Map<String, dynamic> anhCua(dynamic v, DisplayMatrixConfig c) {
      final hoi = {for (final t in c.types) if (t.maxPhotos > 0) t.code};
      return v is Map && v['photos'] is Map
          ? (Map<String, dynamic>.from(v['photos'] as Map)..removeWhere((k, _) => !hoi.contains(k)))
          : <String, dynamic>{};
    }

    final photos = anhCua(value, cfg);
    // Mã SKU hàng của ta theo loại (own_skus, 27/11/2026) — đọc giá trị MỚI NHẤT (ô ảnh / ô mã gọi lại sau khi khung chọn đóng).
    Map<String, dynamic> maCua(dynamic v) =>
        v is Map && v['skus'] is Map ? Map<String, dynamic>.from(v['skus'] as Map) : <String, dynamic>{};
    void ghi(DisplayMatrixCounts counts, Map<String, dynamic> anh, DisplayMatrixCustom c, {Map<String, dynamic>? ma}) {
      // Chỉ mã của loại ĐANG hỏi (cột gõ tay vừa gỡ, loại admin bỏ khỏi ô) — gửi mã loại lạ thì server từ chối "not asked".
      final hoi = {for (final t in base.withCustom(c).types) t.code};
      // …và chỉ loại CÒN hàng của ta theo số đang nhập (form điểm bán không có số hồ sơ để ghép): xoá hết số thì mã cũ không làm ô
      // "có dữ liệu" — server bỏ mã loại không có hàng ⇒ ô bắt buộc sẽ 422 sau khi app đã cho qua.
      final coHang = DisplayMatrixFieldWidget.ownTypes(counts, base.withCustom(c));
      final m = base.ownSkus
          ? ((ma ?? maCua(_formData[field.code]))..removeWhere((k, _) => !hoi.contains(k) || !coHang.contains(k)))
          : null;
      // Ảnh (#26221): ô ảnh loại không có hàng của ta ẩn, nhưng KHÔNG gỡ ảnh ở đây — xoá số để gõ lại là mất ảnh vừa chụp; server
      // bỏ ảnh loại không có hàng của ta khi lưu.
      updateFieldValue(field.code, displayMatrixValue(counts, anh, c, skus: m));
    }

    return DisplayMatrixFieldWidget(
      fieldCode: field.code,
      label: field.label,
      description: field.description,
      isRequired: field.isRequired,
      config: cfg,
      counts: DisplayMatrixFieldWidget.countsOf(value),
      custom: custom,
      errorText: errorText,
      errorKey: _matrixErrorKeys.putIfAbsent(field.code, GlobalKey.new),
      onChanged: (counts, invalid) {
        _matrixInvalid[field.code] = invalid;
        ghi(counts, photos, custom);
      },
      readOnly: field.isReadOnly,
      // Thêm / bỏ thương hiệu – loại gõ tay, xoá một hàng / cột: ghép lại cả giá trị theo cấu hình MỚI (ảnh của loại vừa gỡ bỏ).
      onCustomChanged: field.isReadOnly
          ? null
          : (c, counts, invalid) {
              _matrixInvalid[field.code] = invalid;
              final moi = base.withCustom(c);
              ghi(DisplayMatrixFieldWidget.onlyAsked(counts, moi), anhCua(_formData[field.code], moi), c);
            },
      // Mã SKU hàng của ta của loại — dưới ảnh, chỉ khi loại có hàng của ta (widget tự quyết theo số).
      skuSection: (t) => ProductSkuPicker(
        key: ValueKey('matrix_${field.code}_sku_${t.code}'),
        label: 'Mã SKU hàng ${DisplayMatrixFieldWidget.ownBrandNames(cfg)} — ${t.name}',
        isRequired: true,
        readOnly: field.isReadOnly,
        value: DisplayMatrixFieldWidget.skusOf(value)[t.code] ?? const [],
        onChanged: (list) {
          final cur = _formData[field.code];
          final c = DisplayMatrixCustom.fromValue(cur);
          final moi = base.withCustom(c);
          final ma = maCua(cur)..[t.code] = list;
          ghi(DisplayMatrixFieldWidget.onlyAsked(DisplayMatrixFieldWidget.countsOf(cur), moi), anhCua(cur, moi), c, ma: ma);
        },
      ),
      photoSection: (t) => DynamicPhotoFieldWidget(
        // Loại khác chen lên trước trong lúc đang đóng dấu ⇒ không có khoá thì trạng thái (và ảnh) nhảy sang loại đó.
        key: ValueKey('matrix_${field.code}_photo_${t.code}'),
        field: DynamicFormField(
          code: '${field.code}::${t.code}',
          label: 'Ảnh ${t.name}',
          type: DynamicFormFieldType.photo,
          maxPhotos: t.maxPhotos.clamp(1, 10),
          allowGallery: false,
          isReadOnly: field.isReadOnly,
        ),
        onBusyChanged: (busy) => _setPhotoBusy('${field.code}::${t.code}', busy),
        photoPaths: (photos[t.code] is List ? photos[t.code] as List : const []).map((e) => e.toString()).toList(),
        onChanged: (list) {
          // Đọc giá trị MỚI NHẤT (ảnh loại khác có thể vừa thêm trong lúc máy ảnh/đóng dấu đang chạy).
          final cur = _formData[field.code];
          final c = DisplayMatrixCustom.fromValue(cur);
          final moi = base.withCustom(c);
          // Cột vừa bị gỡ trong lúc máy ảnh / đóng dấu đang chạy ⇒ bỏ ảnh về muộn (server từ chối loại không khai).
          if (!moi.types.any((x) => x.code == t.code && x.maxPhotos > 0)) return;
          final anh = anhCua(cur, moi);
          if (list.isEmpty) {
            anh.remove(t.code);
          } else {
            anh[t.code] = list;
          }
          ghi(DisplayMatrixFieldWidget.onlyAsked(DisplayMatrixFieldWidget.countsOf(cur), moi), anh, c);
        },
      ),
    );
  }

  /// Lỗi của ô ma trận theo luật server (ảnh — hợp đồng đợt 2 §5, số lẻ/trần, ô gõ sai dạng); hợp lệ ⇒ `null`.
  String? _matrixError(DynamicFormField field, dynamic value) {
    if (_matrixInvalid[field.code] == true) return '${field.label} – có ô đếm nhập sai dạng số.';
    final cfg = DisplayMatrixConfig.fromConfig({'matrix': field.matrix}).withCustom(DisplayMatrixCustom.fromValue(value));
    // Chỉ thương hiệu/loại ĐANG hỏi — số của thương hiệu đã tắt không hiện để sửa, không gửi đi (C3).
    final counts = DisplayMatrixFieldWidget.onlyAsked(DisplayMatrixFieldWidget.countsOf(value), cfg);
    final cellErr = DisplayMatrixFieldWidget.countsError(counts, cfg);
    if (cellErr != null) return '${field.label} – $cellErr';
    final photos = value is Map && value['photos'] is Map ? value['photos'] as Map : const {};
    final anhErr = DisplayMatrixFieldWidget.photosError(counts, photos, cfg);
    if (anhErr != null) return '${field.label} – $anhErr';
    final hieuErr = DisplayMatrixFieldWidget.brandsError(counts, photos, cfg);
    if (hieuErr != null) return '${field.label} – $hieuErr';
    final maErr = DisplayMatrixFieldWidget.skusError(counts, DisplayMatrixFieldWidget.skusOf(value), cfg);
    return maErr == null ? null : '${field.label} – $maErr';
  }

  /// Kết quả ô công thức của lần dựng hiện tại (tính một lần mỗi `build`).
  Map<String, num?> _formulaValuesCache = const {};

  Widget _buildFieldWidget(DynamicFormField field) {
    final value = _formData[field.code];
    final errorText = _errors[field.code];
    final focusNode = _getFocusNode(field.code);

    final veRieng = widget.customFieldBuilders?[field.code];
    if (veRieng != null) {
      return veRieng(field, value, errorText, (v) => updateFieldValue(field.code, v));
    }

    switch (field.type) {
      case DynamicFormFieldType.text:
      case DynamicFormFieldType.phone: // bàn phím số + biểu tượng điện thoại theo LOẠI ô (DynamicTextFieldWidget)
        return DynamicTextFieldWidget(
          field: field,
          value: value?.toString(),
          errorText: errorText,
          focusNode: focusNode,
          onChanged: (val) => updateFieldValue(field.code, val),
        );

      case DynamicFormFieldType.longText:
        return DynamicLongTextFieldWidget(
          field: field,
          value: value?.toString(),
          errorText: errorText,
          focusNode: focusNode,
          onChanged: (val) => updateFieldValue(field.code, val),
        );

      case DynamicFormFieldType.number:
        return DynamicNumberFieldWidget(
          field: field,
          value: value is num ? value : (num.tryParse(value?.toString() ?? '') ?? value),
          errorText: errorText,
          focusNode: focusNode,
          onChanged: (val) => updateFieldValue(field.code, val),
        );

      case DynamicFormFieldType.singleChoice:
        return DynamicSingleChoiceFieldWidget(
          field: field,
          value: value,
          errorText: errorText,
          focusNode: focusNode,
          onChanged: (val) => updateFieldValue(field.code, val),
          otherText: _otherText[field.code],
          onOtherChanged: _allowsOther(field) ? (t) => _updateOther(field, t) : null,
        );

      case DynamicFormFieldType.multipleChoice:
        final selectedList = value is List ? List<dynamic>.from(value) : <dynamic>[];
        return DynamicMultipleChoiceFieldWidget(
          field: field,
          selectedValues: selectedList,
          errorText: errorText,
          onChanged: (val) => updateFieldValue(field.code, val),
          otherText: _otherText[field.code],
          onOtherChanged: _allowsOther(field) ? (t) => _updateOther(field, t) : null,
        );

      case DynamicFormFieldType.date:
      case DynamicFormFieldType.time:
      case DynamicFormFieldType.datetime:
        return DynamicDateTimeFieldWidget(
          field: field,
          value: value?.toString(),
          errorText: errorText,
          onChanged: (val) => updateFieldValue(field.code, val),
        );

      case DynamicFormFieldType.photo:
        final photoList = value is List ? List<String>.from(value.map((e) => e.toString())) : <String>[];
        return DynamicPhotoFieldWidget(
          field: field,
          photoPaths: photoList,
          onBusyChanged: (busy) => _setPhotoBusy(field.code, busy),
          errorText: errorText,
          onChanged: (val) => updateFieldValue(field.code, val),
        );

      case DynamicFormFieldType.boolean:
        return DynamicBooleanFieldWidget(
          field: field,
          value: BoolLabels.valueOf(value),
          errorText: errorText,
          onChanged: (val) => updateFieldValue(field.code, val),
        );

      case DynamicFormFieldType.displayMatrix:
        return _buildDisplayMatrix(field, value, errorText);

      case DynamicFormFieldType.repeatGroup:
        final spec = RepeatGroupSpec.fromCustomerSchema(field.group);
        if (spec == null) return const SizedBox.shrink();
        return RepeatGroupFieldWidget(
          field: field,
          spec: spec,
          value: value,
          errorText: errorText,
          savedValue: widget.editing ? widget.savedData[field.code] : null,
          onChanged: (rows) => updateFieldValue(field.code, rows),
        );

      case DynamicFormFieldType.rating:
        final intVal = value is int ? value : (int.tryParse(value?.toString() ?? '') ?? 5);
        return DynamicRatingFieldWidget(
          field: field,
          value: intVal,
          errorText: errorText,
          onChanged: (val) => updateFieldValue(field.code, val),
        );

      case DynamicFormFieldType.gps:
        final gpsMap = value is Map<String, dynamic> ? value : (value is Map ? Map<String, dynamic>.from(value) : null);
        return DynamicGpsFieldWidget(
          field: field,
          value: gpsMap,
          errorText: errorText,
          onChanged: (val) => updateFieldValue(field.code, val),
        );

      case DynamicFormFieldType.location:
        if (field.isCoordsField) {
          double? lat;
          double? lng;
          double? accuracy;
          bool? isMock;

          final val = _formData[field.code];
          if (val is Map) {
            lat = (val['lat'] as num?)?.toDouble() ?? double.tryParse(val['lat']?.toString() ?? '');
            lng = (val['lng'] as num?)?.toDouble() ?? double.tryParse(val['lng']?.toString() ?? '');
            accuracy = (val['accuracy'] as num?)?.toDouble() ?? double.tryParse(val['accuracy']?.toString() ?? '');
            isMock = val['mock'] as bool?;
          } else if (_formData['lat'] != null && _formData['lng'] != null) {
            lat = (_formData['lat'] as num?)?.toDouble() ?? double.tryParse(_formData['lat']?.toString() ?? '');
            lng = (_formData['lng'] as num?)?.toDouble() ?? double.tryParse(_formData['lng']?.toString() ?? '');
          }

          final initialAddr = _formData['address']?.toString() ??
              _formData['delivery_address']?.toString();

          final card = AppMapLocationCard(
            title: (field.label.isEmpty || field.label == 'Toạ độ' || field.label == 'coords')
                ? 'Vị trí điểm bán trên bản đồ'
                : field.label,
            lat: lat,
            lng: lng,
            accuracyM: accuracy,
            isReadOnly: field.isReadOnly,
            isRequired: field.isRequired,
            initialAddress: initialAddr?.trim().isNotEmpty == true ? initialAddr!.trim() : null,
            showCoordinates: false, // Ẩn thông số kinh / vĩ độ dạng text (giống form sửa điểm bán)
            showStyleSwitcher: true, // Cho phép chuyển đổi xem Vệ tinh / Đường phố (giống form sửa điểm bán)
            mapHeight: 250, // Chiều cao 250 (giống form sửa điểm bán)
            zoom: 16.5, // Mức phóng 16.5 (giống form sửa điểm bán)
            locateButtonText: 'LẤY VỊ TRÍ HIỆN TẠI',
            updateButtonText: 'CẬP NHẬT LẠI VỊ TRÍ HIỆN TẠI',
            errorText: errorText,
            onLocationChanged: (newLat, newLng, newAddress) {
              updateFieldValue(field.code, {
                'lat': newLat,
                'lng': newLng,
                'accuracy': accuracy ?? 8.0,
                'mock': isMock ?? false,
              });
              _fillAddressFromMap(newAddress);
            },
            onCoordinatesDetailsChanged: (newLat, newLng, newAddress, newAcc, newMock) {
              updateFieldValue(field.code, {
                'lat': newLat,
                'lng': newLng,
                'accuracy': newAcc != null ? double.parse(newAcc.toStringAsFixed(1)) : 8.0,
                'mock': newMock ?? false,
              });
              _fillAddressFromMap(newAddress);
            },
            onCleared: () {
              updateFieldValue(field.code, null);
            },
          );

          // Ô Vị trí lưu CẢ địa chỉ lẫn toạ độ (chủ hệ thống 21/10/2026): schema không có ô Địa chỉ riêng (admin ẩn) thì
          // vẽ ô chữ Địa chỉ ngay dưới bản đồ — tự điền theo vị trí, người dùng sửa được; lưu vào khoá gốc `address`.
          if (widget.fields.any((f) => f.code == 'address')) return card;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              card,
              const SizedBox(height: 12),
              DynamicLongTextFieldWidget(
                field: const DynamicFormField(
                  code: 'address',
                  label: 'Địa chỉ',
                  type: DynamicFormFieldType.longText,
                  max: 500,
                  placeholder: 'Địa chỉ điểm bán — tự điền khi lấy vị trí, có thể sửa',
                ),
                value: _formData['address']?.toString(),
                focusNode: _getFocusNode('address'),
                onChanged: (val) => updateFieldValue('address', val),
              ),
            ],
          );
        }

        Map<String, dynamic>? locMap = value is Map<String, dynamic>
            ? value
            : (value is Map ? Map<String, dynamic>.from(value) : null);
        return LocationFieldWidget(
          label: field.label,
          isRequired: field.isRequired,
          isReadOnly: field.isReadOnly,
          description: field.helperText,
          maxLength: field.max?.toInt() ?? 500,
          errorText: errorText,
          value: locMap,
          showAddressInput: true,
          showBorderContainer: true,
          onChanged: (val) => updateFieldValue(field.code, val),
        );

      case DynamicFormFieldType.signature:
        return DynamicTextFieldWidget(
          field: field,
          value: value?.toString(),
          errorText: errorText,
          focusNode: focusNode,
          onChanged: (val) => updateFieldValue(field.code, val),
        );

      case DynamicFormFieldType.salesCustomer:
        // Khách hàng One (#26264): giá trị là MÃ chuỗi `KH…` — chọn một: một chuỗi, chọn nhiều: mảng chuỗi
        return ErpPartnerFieldWidget(
          fieldCode: field.code,
          label: field.label,
          description: field.helperText,
          isRequired: field.isRequired,
          isReadOnly: field.isReadOnly,
          multiple: field.erpPartnerMultiple,
          selectedCodes: ErpPartnerFieldWidget.codesFromValue(value),
          errorText: errorText,
          onChanged: (codes) => updateFieldValue(
            field.code,
            ErpPartnerFieldWidget.valueFromCodes(codes, multiple: field.erpPartnerMultiple),
          ),
        );

      case DynamicFormFieldType.geoProvince:
      case DynamicFormFieldType.geoWard:
      case DynamicFormFieldType.geoOldProvince:
      case DynamicFormFieldType.geoOldDistrict:
        // Tỉnh/Xã (và Tỉnh cũ/Huyện cũ) theo danh mục đã lưu máy (chạy offline). Ô con đọc tỉnh đang chọn ở ô cha
        // (`dependsOn`; ô xã cứng của điểm bán mặc định `province_id`, ô huyện cũ không có ô cha ⇒ khoá).
        final level = GeoSelectFieldWidget.levelOf(field.type)!;
        final cha = level == GeoLevel.ward ? (field.dependsOn ?? 'province_id') : field.dependsOn;
        return GeoSelectFieldWidget(
          field: field,
          level: level,
          provinceId: level.isChild && cha != null ? GeoSelectFieldWidget.idOf(_formData[cha]) : null,
          value: value,
          errorText: errorText,
          onChanged: (id) => _updateGeo(field, id),
        );

      case DynamicFormFieldType.heading:
        final moTa = field.helperText?.trim() ?? '';
        // Dòng mô tả của tiêu đề cấp 1 đã thành tiêu đề khung mục / tiêu đề cấp 1 nhãn rỗng: chỉ vẽ dòng mô tả.
        if (field.isSectionDescription || (field.level != 2 && field.label.trim().isEmpty)) {
          return moTa.isEmpty
              ? const SizedBox.shrink()
              : Padding(padding: const EdgeInsets.only(bottom: kFormFieldSpacing), child: HeadingFieldWidget.descriptionText(context, moTa));
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: kFormFieldSpacing),
          child: HeadingFieldWidget(code: field.code, title: field.label, description: field.helperText, level: field.level),
        );

      case DynamicFormFieldType.note:
        return Padding(
          padding: const EdgeInsets.only(bottom: kFormFieldSpacing),
          child: NoteFieldWidget(title: field.label, description: field.helperText),
        );

      case DynamicFormFieldType.formula:
        // Chỉ đọc: số tự tính lại mỗi lần đổi giá trị ô khác (updateFieldValue ⇒ setState ⇒ build).
        return DynamicFormFieldWrapper(
          field: field,
          child: FormulaValueBox(value: _formulaValuesCache[field.code], config: field.formula),
        );
    }
  }
}
