import 'package:flutter/material.dart';
import '../bool_labels.dart';
import '../choice_other.dart';
import '../formula_evaluator.dart';
import '../../network/outlet_contract.dart';

/// Các kiểu dữ liệu của trường form động do API trả về
enum DynamicFormFieldType {
  /// Văn bản ngắn (1 dòng)
  text,

  /// Văn bản dài (nhiều dòng / textarea)
  longText,

  /// Kiểu số (nguyên, thực, tiền tệ, số lượng)
  number,

  /// Lựa chọn 1 (Radio list, Dropdown, hoặc Chip đơn)
  singleChoice,

  /// Lựa chọn nhiều (Checkbox list, Multi-select chips)
  multipleChoice,

  /// Chọn ngày
  date,

  /// Chọn giờ
  time,

  /// Chọn ngày & giờ
  datetime,

  /// Chụp ảnh / Chọn ảnh đính kèm
  photo,

  /// Bật / Tắt (Boolean switch / Checkbox)
  boolean,

  /// Đánh giá sao / Thang điểm
  rating,

  /// Lấy tọa độ GPS (Vị trí cũ)
  gps,

  /// Ô Địa chỉ + Tọa độ GPS (Spec 13/10/2026)
  location,

  /// Chữ ký điện tử
  signature,

  /// Khách hàng One (`ref_sales_customer`, #26264; thay ô theo mã ERP `ref_erp_partner` — gỡ ở bản 22, #26369) — danh sách ở
  /// `/dms/sales-customer-options`, giá trị là
  /// MÃ khách `KH…`
  salesCustomer,

  /// Tỉnh/thành theo danh mục đơn vị hành chính (`ref_province`, #24072) — giá trị là ID, danh sách ở danh mục đã lưu máy
  geoProvince,

  /// Xã/phường (`ref_ward`) — lọc theo ô tỉnh ở [DynamicFormField.dependsOn], giá trị là ID
  geoWard,

  /// Tỉnh CŨ trước 01/07/2025 (`ref_old_province`) — giá trị là ID, danh sách ở danh mục đã lưu máy (`old_provinces`)
  geoOldProvince,

  /// Quận/huyện CŨ (`ref_old_district`) — lọc theo ô tỉnh cũ ở [DynamicFormField.dependsOn], giá trị là ID
  geoOldDistrict,

  /// Số điện thoại (`phone`) — bàn phím số, chuẩn hoá + kiểm dạng số VN (`PhoneUtils`), gửi chuỗi chỉ chữ số
  phone,

  /// Ô CÔNG THỨC (`formula`) — chỉ đọc, app tự tính từ các ô khác theo [DynamicFormField.formula]; không gửi lên
  /// (server tự tính lại và lưu)
  formula,

  /// Ma trận trưng bày SOS (`display_matrix`, #24773): số đếm theo thương hiệu × loại + ảnh theo loại; danh mục ở
  /// [DynamicFormField.matrix]. Giá trị `{counts, photos}`.
  displayMatrix,

  /// NHÓM TRƯỜNG LẶP (`group_table`, 19/11/2026): nhiều dòng cùng bộ ô con — đặc tả ở [DynamicFormField.group]
  /// (`RepeatGroupSpec`), giá trị là mảng dòng `[{line_id, …}]`.
  repeatGroup,

  /// Ô TRÌNH BÀY — tiêu đề phần (`heading`), cấp ở [DynamicFormField.level]; không thu giá trị
  heading,

  /// Ô TRÌNH BÀY — Ghi chú hướng dẫn (`note`): tiêu đề [DynamicFormField.label], bấm mở/thu nội dung
  /// [DynamicFormField.helperText] (HTML đã làm sạch); không thu giá trị
  note;

  /// Ô chỉ để trình bày (tiêu đề / ghi chú): không có giá trị, không vào formData gửi đi, không kiểm bắt buộc.
  bool get isDisplayOnly => this == heading || this == note;

  /// Chuyển đổi chuỗi type từ API (case-insensitive) sang enum
  static DynamicFormFieldType fromString(String? typeStr) {
    if (typeStr == null) return DynamicFormFieldType.text;
    final clean = typeStr.trim().toLowerCase().replaceAll('-', '_');

    switch (clean) {
      case 'text':
      case 'string':
      case 'varchar':
      case 'char':
      case 'input':
        return DynamicFormFieldType.text;

      case 'long_text':
      case 'longtext':
      case 'textarea':
      case 'paragraph':
      case 'description':
        return DynamicFormFieldType.longText;

      case 'number':
      case 'numeric':
      case 'integer':
      case 'int':
      case 'float':
      case 'double':
      case 'decimal':
      case 'currency':
      case 'money':
        return DynamicFormFieldType.number;

      case 'single_choice':
      case 'singlechoice':
      case 'radio':
      case 'select':
      case 'dropdown':
      case 'combobox':
      case 'choice':
        return DynamicFormFieldType.singleChoice;

      case 'multiple_choice':
      case 'multiplechoice':
      case 'multi_choice':
      case 'checkbox':
      case 'multi_select':
      case 'multiselect':
      case 'tags':
        return DynamicFormFieldType.multipleChoice;

      case 'date':
      case 'datepicker':
        return DynamicFormFieldType.date;

      case 'time':
      case 'timepicker':
        return DynamicFormFieldType.time;

      case 'datetime':
      case 'datetimepicker':
      case 'timestamp':
        return DynamicFormFieldType.datetime;

      case 'photo':
      case 'image':
      case 'camera':
      case 'picture':
      case 'attachment':
      case 'file':
        return DynamicFormFieldType.photo;

      case 'group_table':
        return DynamicFormFieldType.repeatGroup;

      case 'boolean':
      case 'bool':
      case 'switch':
      case 'toggle':
        return DynamicFormFieldType.boolean;

      case 'rating':
      case 'star':
      case 'score':
      case 'scale':
        return DynamicFormFieldType.rating;

      case 'location':
      case 'address':
      case 'dia_chi':
      case 'map_location':
      case 'vitri':
        return DynamicFormFieldType.location;

      case 'gps':
      case 'coords':
      case 'coordinates':
      case 'lat_lng':
        return DynamicFormFieldType.gps;

      case 'signature':
      case 'sign':
        return DynamicFormFieldType.signature;

      case 'display_matrix':
        return DynamicFormFieldType.displayMatrix;

      // Bí danh `ref_erp_partner` (#26369): loại đã gỡ ở máy chủ — máy chủ đổi ô TẠI CHỖ (giữ mã ô) sang `ref_sales_customer`, nên ô cũ còn
      // trong bộ đệm (biểu mẫu khảo sát, hồ sơ điểm bán, ảnh chụp phiếu cũ) vẫn tra đúng danh sách khách One của ô đó; mã ERP đã lưu máy chủ
      // quy về mã khách lúc nộp. Không có bí danh thì ô rơi xuống ô gõ chữ, ghi đè mảng mã bằng chuỗi.
      case 'ref_sales_customer':
      case 'ref_erp_partner':
        return DynamicFormFieldType.salesCustomer;

      case 'ref_province':
        return DynamicFormFieldType.geoProvince;

      case 'ref_ward':
        return DynamicFormFieldType.geoWard;

      case 'ref_old_province':
        return DynamicFormFieldType.geoOldProvince;

      case 'ref_old_district':
        return DynamicFormFieldType.geoOldDistrict;

      case 'phone':
        return DynamicFormFieldType.phone;

      case 'formula':
        return DynamicFormFieldType.formula;

      case 'heading':
        return DynamicFormFieldType.heading;

      case 'note':
        return DynamicFormFieldType.note;

      default:
        return DynamicFormFieldType.text;
    }
  }
}

/// Lựa chọn cho các trường SingleChoice hoặc MultipleChoice
class DynamicFormOption {
  final String label;
  final dynamic value;
  final String? code;
  final IconData? icon;
  final Color? color;
  final String? description;

  const DynamicFormOption({
    required this.label,
    required this.value,
    this.code,
    this.icon,
    this.color,
    this.description,
  });

  factory DynamicFormOption.fromJson(dynamic json) {
    if (json is String) {
      return DynamicFormOption(label: json, value: json);
    }
    if (json is Map<String, dynamic>) {
      return DynamicFormOption(
        label: json['label']?.toString() ?? json['name']?.toString() ?? json['title']?.toString() ?? json['value']?.toString() ?? '',
        value: json['value'] ?? json['id'] ?? json['code'] ?? '',
        code: json['code']?.toString(),
        description: json['description']?.toString(),
      );
    }
    return DynamicFormOption(label: json.toString(), value: json);
  }
}

/// Model đặc tả 1 trường nhập liệu động nhận từ API
class DynamicFormField {
  /// Mã định danh của trường (field code / key dùng khi submit JSON)
  final String code;

  /// Tiêu đề / Tên hiển thị của trường
  final String label;

  /// Kiểu dữ liệu nhập
  final DynamicFormFieldType type;

  /// Gợi ý nhập liệu (placeholder / hint text)
  final String? placeholder;

  /// Hướng dẫn chi tiết bên dưới trường
  final String? helperText;

  /// Bắt buộc nhập hay không
  final bool isRequired;

  /// Chỉ đọc (không cho chỉnh sửa)
  final bool isReadOnly;

  /// Giá trị mặc định / hiện tại
  final dynamic initialValue;

  /// Danh sách tùy chọn (cho single/multiple choice)
  final List<DynamicFormOption> options;

  /// Đơn vị đo / Ký hiệu tiền tệ phía sau (VD: 'VNĐ', 'kg', '%', 'thùng')
  final String? suffixText;

  /// Ký hiệu phía trước
  final String? prefixText;

  /// Giá trị nhỏ nhất (cho number/rating/date)
  final num? min;

  /// Giá trị lớn nhất (cho number/rating/date)
  final num? max;

  /// Bước nhảy (cho number)
  final num? step;

  /// Số lượng ảnh tối đa cho phép chụp
  final int maxPhotos;

  /// Cho phép chọn ảnh từ thư viện thiết bị (nếu false chỉ cho phép chụp từ camera)
  final bool allowGallery;

  /// Loại trường: 'fixed' hoặc 'dynamic'
  final String? kind;

  /// Nguồn dữ liệu: 'fixed', 'mobiwork', v.v.
  final String? source;

  /// Danh mục liên kết: 'customer_type', 'region', 'sales_channel', 'sales_territory'.
  final String? catalog;

  /// Giá trị server tính sẵn cho người đang đăng nhập (khoá `default` — ô Kênh/Tuyến bật "tự điền theo phòng ban",
  /// #23819). CHỈ dùng khi TẠO mới (màn thêm điểm bán gán vào `initialValue`); màn sửa bỏ qua để không điền vào điểm bán
  /// đã có. Ô chọn nhiều: server gửi MẢNG.
  final dynamic defaultValue;

  /// Ô Khách hàng One (`ref_sales_customer`) cho chọn nhiều khách — đọc từ `sales_customer.multiple` của schema (bộ đệm ô cũ: `erp_partner`)
  final bool erpPartnerMultiple;

  /// Kiểu chọn admin đặt cho ô cứng chọn từ danh mục (ô Kênh — khoá `choice.multiple` của schema, chốt 21/10/2026);
  /// `null` = server không gửi (ô khác / server cũ).
  final bool? choiceMultiple;

  /// Kiểu hiển thị admin đặt (`choice.display`): `list` = bày hết lựa chọn ra (nút tròn / ô tick), `dropdown` = xổ
  /// xuống; `null` = theo mặc định của widget.
  final String? choiceDisplay;

  /// Ô chọn có danh sách gõ tay cho nhập «Khác…» (khoá phẳng `allow_other` của schema điểm bán, hoặc
  /// `config.allow_other`) — xem [ChoiceOther].
  final bool allowOther;

  /// Ô Đúng/Sai: cặp nhãn hai nút [đúng, sai] — khoá phẳng `bool_labels` hoặc `config.bool_labels` ([BoolLabels]).
  final (String, String) boolLabels;

  /// Mã ô CHA mà ô này lọc theo (`depends_on[0].field_code` của schema — ô Xã → ô Tỉnh, #24072); `null` = không phụ thuộc.
  final String? dependsOn;

  /// Điều kiện hiển thị (`show_if` của schema — cây `all`/`any`/lá `{field, op, value}`, cùng định dạng biểu mẫu thị
  /// trường); `null` = luôn hiện (ô cứng, server/bản lưu máy cũ không có khoá).
  final dynamic showIf;

  /// Bắt buộc THEO ĐIỀU KIỆN (`required_if` của schema, #25067) — cùng dạng cây [showIf]; ô vẫn hiện, chỉ đòi điền khi cây
  /// đúng (xem `customerRequiredIfCodes`). `null` = không (ô cứng, schema cũ).
  final dynamic requiredIf;

  /// «Ẩn trên app (vẫn gửi dữ liệu)» (`hidden_on_app`, chốt 20/11/2026): form KHÔNG vẽ ô nhưng giữ widget sống ngoài màn hình
  /// để giá trị điền sẵn / giá trị đang lưu vẫn gửi; app không kiểm ô này (server kiểm).
  final bool hiddenOnApp;

  /// Cấu hình ô công thức (khoá `formula` của schema: `{expr, format, decimals, blank}`); `null` = không phải ô công thức
  /// (ô khác / server hoặc bản lưu máy cũ không có khoá).
  final FormulaConfig? formula;

  /// Tên nhóm / Section (để gom nhóm form)
  final String? section;

  /// Huy hiệu / Badge hiển thị bên cạnh label (ví dụ: 'Danh sách chọn')
  final String? badge;

  /// Thứ tự sắp xếp
  final int order;

  /// Cấp của ô tiêu đề ([DynamicFormFieldType.heading], khoá phẳng `level` của schema): 1 = tiêu đề mở mục, 2 = tiêu
  /// đề con (chữ nhỏ hơn, thụt vào). Ô khác / thiếu / không hợp lệ ⇒ 1.
  final int level;

  /// DANH TÍNH mục khi [section] mở bởi ô tiêu đề của Cấu hình trường (= mã ô tiêu đề); `null` = mục app tự đặt.
  /// Form nhóm ô theo danh tính này (hai tiêu đề cùng nhãn là hai mục khác nhau) và KHÔNG đoán kiểu mục theo chữ trong
  /// tên (mục "động" bỏ khung, mục "vị trí" thành khối bản đồ).
  final String? sectionKey;

  /// Ô tiêu đề này chỉ còn là DÒNG MÔ TẢ của tiêu đề cấp 1 (tên tiêu đề đã thành tiêu đề khung mục) — form chỉ vẽ mô
  /// tả, và gắn nó vào khúc vẽ đầu tiên của mục.
  final bool isSectionDescription;

  /// Danh mục của ô ma trận trưng bày (`matrix` của schema: thương hiệu + loại đang bật); `null` với ô khác.
  final Map? matrix;

  /// Đặc tả NHÓM TRƯỜNG LẶP (khoá `group` của schema: `{min_rows, max_rows, columns[]}`) — đọc bằng
  /// `RepeatGroupSpec.fromCustomerSchema`; `null` với ô khác.
  final Map? group;

  /// Ô chỉ để trình bày (tiêu đề / ghi chú) — xem [DynamicFormFieldType.isDisplayOnly].
  bool get isDisplayOnly => type.isDisplayOnly;

  /// Chú giải / Hướng dẫn nhập trường
  String? get description => helperText;

  const DynamicFormField({
    required this.code,
    required this.label,
    required this.type,
    this.placeholder,
    this.helperText,
    this.isRequired = false,
    this.isReadOnly = false,
    this.initialValue,
    this.options = const [],
    this.suffixText,
    this.prefixText,
    this.min,
    this.max,
    this.step,
    this.maxPhotos = 5,
    this.allowGallery = true,
    this.kind,
    this.source,
    this.catalog,
    this.defaultValue,
    this.erpPartnerMultiple = false,
    this.choiceMultiple,
    this.choiceDisplay,
    this.allowOther = false,
    this.boolLabels = ('Có', 'Không'),
    this.dependsOn,
    this.showIf,
    this.requiredIf,
    this.hiddenOnApp = false,
    this.formula,
    this.section,
    this.badge,
    this.order = 0,
    this.level = 1,
    this.sectionKey,
    this.isSectionDescription = false,
    this.matrix,
    this.group,
  });

  /// Cấp tiêu đề — luật CHUNG form điểm bán và biểu mẫu thị trường: khoá phẳng `level` (schema điểm bán) rồi
  /// `config.level`; chỉ 2 là tiêu đề con, thiếu / không hợp lệ ⇒ 1.
  static int headingLevelOf(Map<dynamic, dynamic> json) {
    final raw = json['level'] ?? (json['config'] is Map ? (json['config'] as Map)['level'] : null);
    final level = raw is num ? raw.toInt() : int.tryParse(raw?.toString().trim() ?? '');
    return level == 2 ? 2 : 1;
  }

  factory DynamicFormField.fromJson(Map<String, dynamic> json) {
    final typeStr = json['type']?.toString() ??
        json['input_type']?.toString() ??
        json['data_type']?.toString();
    var type = DynamicFormFieldType.fromString(typeStr);
    // `note` là Ghi chú hướng dẫn (ô trình bày) CHỈ khi là loại ô của server (`input_type`); khoá cũ `type`/`data_type`
    // = 'note' là ô Ghi chú NHẬP LIỆU kiểu cũ ⇒ giữ ô chữ dài thu giá trị.
    if (type == DynamicFormFieldType.note && (json['type'] != null || json['input_type'] == null)) {
      type = DynamicFormFieldType.longText;
    }
    final formula = FormulaConfig.fromMap(json['formula']);
    if (formula != null) type = DynamicFormFieldType.formula;

    List<DynamicFormOption> opts = [];
    if (json['options'] is List) {
      opts = (json['options'] as List)
          .map((o) => DynamicFormOption.fromJson(o))
          .toList();
    } else if (json['items'] is List) {
      opts = (json['items'] as List)
          .map((o) => DynamicFormOption.fromJson(o))
          .toList();
    } else if (json['values'] is List) {
      opts = (json['values'] as List)
          .map((o) => DynamicFormOption.fromJson(o))
          .toList();
    }

    final kind = json['kind']?.toString();
    // Ô CỨNG của schema điểm bán theo hợp đồng mới mang tên `outlet_type_id`/`outlet_type` — đưa về mã app dùng nội bộ.
    String fixedName(String v) => kind == 'fixed' ? OutletContract.internalFieldCode(v) : v;
    final code = fixedName(json['code']?.toString() ??
        json['name']?.toString() ??
        json['id']?.toString() ??
        json['key']?.toString() ??
        '');

    // Đảm bảo photo_file_id hoặc các trường ảnh nhận diện đúng DynamicFormFieldType.photo
    if (code == 'photo_file_id' || code == 'photo_token' || code == 'photo') {
      type = DynamicFormFieldType.photo;
    } else if (code == 'coords') {
      type = DynamicFormFieldType.location;
    }

    // Đọc số lượng ảnh tối đa từ max_files, max_photos, max hoặc max_count
    final parsedMaxPhotos = json['max_files'] is int
        ? json['max_files'] as int
        : (json['max_photos'] is int
            ? json['max_photos'] as int
            : (json['max'] is int
                ? json['max'] as int
                : (json['max_count'] is int
                    ? json['max_count'] as int
                    : int.tryParse(json['max_files']?.toString() ??
                        json['max_photos']?.toString() ??
                        json['max']?.toString() ??
                        json['max_count']?.toString() ??
                        ''))));

    final effectiveMaxPhotos = parsedMaxPhotos ?? (code == 'photo_file_id' ? 10 : 5);

    String label = json['label']?.toString() ??
        json['title']?.toString() ??
        json['name']?.toString() ??
        '';
    if (label.isEmpty && code == 'photo_file_id') {
      label = 'Ảnh điểm bán';
    } else if (label.isEmpty && code == 'coords') {
      label = 'Vị trí điểm bán trên bản đồ';
    }

    String? helperText = json['description']?.toString() ??
        json['helper_text']?.toString() ??
        json['help_text']?.toString() ??
        json['note']?.toString();
    if (helperText == null && (code == 'photo_file_id' || type == DynamicFormFieldType.photo)) {
      helperText = 'Chụp hoặc tải lên tối đa $effectiveMaxPhotos ảnh thực tế tại điểm bán';
    }

    // Xác định section tự động nếu API chưa truyền section tường minh
    // `group` là TÊN MỤC chỉ khi là chuỗi — với ô nhóm trường lặp nó là đặc tả (Map), đọc thành tên mục là ra chuỗi rác.
    String? section = json['section']?.toString() ??
        (json['group'] is String ? json['group'] as String : null) ??
        json['category']?.toString();
    if (section == null || section.isEmpty) {
      if (kind == 'dynamic' || code.startsWith('mw_')) {
        section = 'Thông tin mở rộng (Động)';
      } else if (['code', 'name', 'customer_type_id', 'channel_id', 'region_id', 'status'].contains(code)) {
        section = 'Thông tin chung';
      } else if (['phone', 'email', 'contact_name', 'contact_title', 'birthday'].contains(code)) {
        section = 'Thông tin liên hệ';
      } else if (['address', 'delivery_address', 'province_name', 'ward_name', 'province_id', 'ward_id'].contains(code)) {
        section = 'Địa chỉ giao dịch';
      } else if (['lat', 'lng', 'coords'].contains(code)) {
        section = 'Vị trí trên bản đồ';
      } else if (['photo_file_id', 'photo', 'photo_token'].contains(code) || type == DynamicFormFieldType.photo) {
        section = 'Hình ảnh điểm bán';
      } else {
        section = 'Thông tin khác';
      }
    }

    return DynamicFormField(
      code: code,
      label: label,
      type: type,
      placeholder: json['placeholder']?.toString() ?? json['hint']?.toString(),
      helperText: helperText,
      // Ô công thức / ô trình bày không bao giờ bắt buộc (không có ô nhập).
      isRequired: formula == null &&
          !type.isDisplayOnly &&
          (json['required'] == true || json['is_required'] == true || json['is_required'] == 1),
      isReadOnly: json['read_only'] == true ||
          json['is_readonly'] == true ||
          json['readonly'] == true,
      initialValue: json['value'] ?? json['default_value'] ?? json['initial_value'],
      options: opts,
      suffixText: json['suffix']?.toString() ?? json['unit']?.toString(),
      prefixText: json['prefix']?.toString(),
      min: json['min'] is num ? json['min'] as num : num.tryParse(json['min']?.toString() ?? ''),
      max: json['max'] is num ? json['max'] as num : num.tryParse(json['max']?.toString() ?? ''),
      step: json['step'] is num ? json['step'] as num : num.tryParse(json['step']?.toString() ?? ''),
      maxPhotos: effectiveMaxPhotos,
      allowGallery: json['allow_gallery'] == null
          ? false
          : (json['allow_gallery'] == true ||
              json['allow_gallery'] == 1 ||
              json['allow_gallery'] == 'true'),
      kind: kind,
      source: json['source']?.toString(),
      catalog: json['catalog'] == null ? null : fixedName(json['catalog'].toString()),
      defaultValue: json['default'],
      erpPartnerMultiple: (json['sales_customer'] is Map && (json['sales_customer'] as Map)['multiple'] == true) ||
          // Bộ đệm ô `ref_erp_partner` cũ (bí danh — xem [DynamicFormFieldType] `ref_erp_partner`) mang cờ ở khoá `erp_partner`.
          (json['erp_partner'] is Map && (json['erp_partner'] as Map)['multiple'] == true),
      choiceMultiple: json['choice'] is Map && (json['choice'] as Map)['multiple'] is bool
          ? (json['choice'] as Map)['multiple'] as bool
          : null,
      choiceDisplay: json['choice'] is Map ? (json['choice'] as Map)['display']?.toString() : null,
      allowOther: ChoiceOther.enabledIn(json),
      boolLabels: BoolLabels.of(json),
      dependsOn: json['depends_on'] is List && (json['depends_on'] as List).isNotEmpty && (json['depends_on'] as List).first is Map
          ? ((json['depends_on'] as List).first as Map)['field_code']?.toString()
          : null,
      showIf: json['show_if'],
      requiredIf: json['required_if'],
      hiddenOnApp: json['hidden_on_app'] == true,
      formula: formula,
      section: section,
      badge: json['badge']?.toString(),
      order: json['order'] is int ? json['order'] as int : (int.tryParse(json['order']?.toString() ?? '') ?? 0),
      level: headingLevelOf(json),
      matrix: json['matrix'] is Map ? json['matrix'] as Map : null,
      group: json['group'] is Map ? json['group'] as Map : null,
    );
  }

  DynamicFormField copyWith({
    String? code,
    String? label,
    DynamicFormFieldType? type,
    String? placeholder,
    String? helperText,
    bool? isRequired,
    bool? isReadOnly,
    dynamic initialValue,
    bool clearInitialValue = false,
    List<DynamicFormOption>? options,
    String? suffixText,
    String? prefixText,
    num? min,
    num? max,
    num? step,
    int? maxPhotos,
    bool? allowGallery,
    String? kind,
    String? source,
    String? catalog,
    dynamic defaultValue,
    bool? erpPartnerMultiple,
    bool? choiceMultiple,
    String? choiceDisplay,
    bool? allowOther,
    (String, String)? boolLabels,
    String? dependsOn,
    dynamic showIf,
    dynamic requiredIf,
    bool? hiddenOnApp,
    FormulaConfig? formula,
    String? section,
    String? badge,
    int? order,
    int? level,
    String? sectionKey,
    bool? isSectionDescription,
    Map? matrix,
    Map? group,
  }) {
    return DynamicFormField(
      code: code ?? this.code,
      label: label ?? this.label,
      type: type ?? this.type,
      placeholder: placeholder ?? this.placeholder,
      helperText: helperText ?? this.helperText,
      isRequired: isRequired ?? this.isRequired,
      isReadOnly: isReadOnly ?? this.isReadOnly,
      initialValue: clearInitialValue ? null : (initialValue ?? this.initialValue),
      options: options ?? this.options,
      suffixText: suffixText ?? this.suffixText,
      prefixText: prefixText ?? this.prefixText,
      min: min ?? this.min,
      max: max ?? this.max,
      step: step ?? this.step,
      maxPhotos: maxPhotos ?? this.maxPhotos,
      allowGallery: allowGallery ?? this.allowGallery,
      kind: kind ?? this.kind,
      source: source ?? this.source,
      catalog: catalog ?? this.catalog,
      defaultValue: defaultValue ?? this.defaultValue,
      erpPartnerMultiple: erpPartnerMultiple ?? this.erpPartnerMultiple,
      choiceMultiple: choiceMultiple ?? this.choiceMultiple,
      choiceDisplay: choiceDisplay ?? this.choiceDisplay,
      allowOther: allowOther ?? this.allowOther,
      boolLabels: boolLabels ?? this.boolLabels,
      dependsOn: dependsOn ?? this.dependsOn,
      showIf: showIf ?? this.showIf,
      requiredIf: requiredIf ?? this.requiredIf,
      hiddenOnApp: hiddenOnApp ?? this.hiddenOnApp,
      formula: formula ?? this.formula,
      section: section ?? this.section,
      badge: badge ?? this.badge,
      order: order ?? this.order,
      level: level ?? this.level,
      sectionKey: sectionKey ?? this.sectionKey,
      isSectionDescription: isSectionDescription ?? this.isSectionDescription,
      matrix: matrix ?? this.matrix,
      group: group ?? this.group,
    );
  }

  /// Kiểm tra xem có phải ô cứng toạ độ GPS (coords) theo spec 15/10/2026 không
  bool get isCoordsField => code.toLowerCase() == 'coords';
}
