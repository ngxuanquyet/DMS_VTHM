import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/dynamic_form/dynamic_form_builder.dart';
import 'package:vthm_dms/core/dynamic_form/models/dynamic_form_field.dart';

/// #24698 vòng 4: ô động điểm bán CHƯA có giá trị nhận mặc định của form (có/không = false…) — màn sửa không được gửi mặc
/// định đó khi người dùng không đụng tới (trước đây mỗi lần sửa hồ sơ ghi `false` thật vào ô có/không).
void main() {
  testWidgets('ô mang giá trị mặc định chưa đụng tới ⇒ isUntouchedDefault; đụng tới / có giá trị nạp sẵn ⇒ không', (t) async {
    final key = GlobalKey<DynamicFormBuilderState>();
    await t.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DynamicFormBuilder(
              key: key,
              fields: const [
                DynamicFormField(code: 'co_tu_lanh', label: 'Có tủ lạnh', type: DynamicFormFieldType.boolean),
                DynamicFormField(code: 'co_ke', label: 'Có kệ', type: DynamicFormFieldType.boolean),
                DynamicFormField(code: 'co_bien', label: 'Có biển', type: DynamicFormFieldType.boolean, initialValue: true),
                DynamicFormField(code: 'an_tren_app', label: 'Ẩn trên app', type: DynamicFormFieldType.boolean, isRequired: true, hiddenOnApp: true),
                DynamicFormField(code: 'chi_doc', label: 'Chỉ đọc', type: DynamicFormFieldType.boolean, isRequired: true, isReadOnly: true),
              ],
              initialData: const {'co_ke': true},
            ),
          ),
        ),
      ),
    ));
    final s = key.currentState!;
    expect(s.isUntouchedDefault('co_tu_lanh'), isTrue);
    // Từ 08/12/2026 ô Đúng/Sai chưa bấm = chưa trả lời (`null`, hai nút đều trắng), không còn mặc định «Không».
    expect(s.getFormData()['co_tu_lanh'], isNull);
    // Ô ẨN trên app không ai bấm được ⇒ giữ mặc định `false` như trước (không thì ô bắt buộc bị bật lên chặn lưu — review 08/12).
    expect(s.getFormData()['an_tren_app'], false);
    // Ô CHỈ ĐỌC (không bấm được) bắt buộc ⇒ cũng giữ `false`, không thì chặn lưu mãi (review bản 22).
    expect(s.getFormData()['chi_doc'], false);
    expect(s.isUntouchedDefault('co_ke'), isFalse);
    expect(s.isUntouchedDefault('co_bien'), isFalse, reason: 'giá trị điền sẵn theo cấu hình là giá trị thật — gửi');

    s.updateFieldValue('co_tu_lanh', false);
    expect(s.isUntouchedDefault('co_tu_lanh'), isFalse, reason: 'người dùng chọn "Không" thật thì gửi');
  });
}
