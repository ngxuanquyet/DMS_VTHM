import 'package:flutter/material.dart';
import '../../widgets/form_fields/form_field_parts.dart';
import '../models/dynamic_form_field.dart';
import 'dynamic_form_field_wrapper.dart';

/// Ô Đúng/Sai — hai nút Có/Không · Đúng/Sai bên phải tên ô ([FormBoolChoiceTile], chốt 08/12/2026); `null` = chưa chọn.
class DynamicBooleanFieldWidget extends StatelessWidget {
  final DynamicFormField field;
  final bool? value;
  final ValueChanged<bool> onChanged;
  final String? errorText;

  const DynamicBooleanFieldWidget({
    super.key,
    required this.field,
    required this.value,
    required this.onChanged,
    this.errorText,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: kFormFieldSpacing),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FormBoolChoiceTile(
            title: FormFieldLabel(
              label: field.label,
              isRequired: field.isRequired,
              description: field.description,
              asTextWidget: true,
              trailing: DynamicFieldBadge.of(field),
            ),
            value: value,
            yesLabel: field.boolLabels.$1,
            noLabel: field.boolLabels.$2,
            hasError: errorText != null,
            onChanged: field.isReadOnly ? null : onChanged,
          ),
          if (errorText != null && errorText!.isNotEmpty) FormFieldErrorText(errorText!),
        ],
      ),
    );
  }
}
