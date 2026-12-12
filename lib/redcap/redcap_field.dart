/// A field of the REDCap data dictionary, as far as a form needs it.
class RedcapField {
  final String name;
  final String type;
  final String label;

  /// Raw code → label, for radio, dropdown, yesno and truefalse fields.
  final Map<String, String> choices;

  /// REDCap's validation (`date_ymd`, `date_dmy`, `integer`...), if any.
  final String validation;
  final bool required;

  const RedcapField({
    required this.name,
    required this.type,
    required this.label,
    this.choices = const {},
    this.validation = '',
    this.required = false,
  });

  bool get isDate => validation.startsWith('date_');

  /// A field answered with a choice (yes/no, radio, dropdown).
  bool get isChoice => choices.isNotEmpty;

  factory RedcapField.fromMetadata(Map<dynamic, dynamic> m) {
    final type = m['field_type']?.toString() ?? 'text';
    final choices = switch (type) {
      'yesno' => const {'1': 'Yes', '0': 'No'},
      'truefalse' => const {'1': 'True', '0': 'False'},
      'radio' || 'dropdown' => parseChoices(m['select_choices_or_calculations']?.toString() ?? ''),
      _ => const <String, String>{},
    };
    return RedcapField(
      name: m['field_name']?.toString() ?? '',
      type: type,
      label: plainLabel(m['field_label']?.toString() ?? ''),
      choices: choices,
      validation: m['text_validation_type_or_show_slider_number']?.toString() ?? '',
      required: m['required_field']?.toString() == 'y',
    );
  }
}

/// `1, Sí | 0, No` → {'1': 'Sí', '0': 'No'}.
Map<String, String> parseChoices(String text) {
  final out = <String, String>{};
  for (final part in text.split('|')) {
    final comma = part.indexOf(',');
    if (comma < 0) continue;
    final code = part.substring(0, comma).trim();
    if (code.isNotEmpty) out[code] = part.substring(comma + 1).trim();
  }
  return out;
}

/// A REDCap label without its HTML tags and with single spaces.
String plainLabel(String html) => html
    .replaceAll(RegExp(r'<[^>]*>'), ' ')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
