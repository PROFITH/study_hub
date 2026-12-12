/// REDCap data dictionaries: read, compare and merge them without ever
/// changing what a project already has.
///
/// REDCap's API replaces the whole dictionary when one is imported, so
/// "adding fields" means: export the current one, keep every row as it is,
/// insert only the fields it lacks, and import (or upload) the result.
library;

/// The columns of a dictionary, as the API names them, in the order of the
/// CSV that REDCap's Data Dictionary page takes.
const dictionaryColumns = [
  'field_name',
  'form_name',
  'section_header',
  'field_type',
  'field_label',
  'select_choices_or_calculations',
  'field_note',
  'text_validation_type_or_show_slider_number',
  'text_validation_min',
  'text_validation_max',
  'identifier',
  'branching_logic',
  'required_field',
  'custom_alignment',
  'question_number',
  'matrix_group_name',
  'matrix_ranking',
  'field_annotation',
];

/// The header row of REDCap's dictionary CSV.
const dictionaryCsvHeader = [
  'Variable / Field Name',
  'Form Name',
  'Section Header',
  'Field Type',
  'Field Label',
  'Choices, Calculations, OR Slider Labels',
  'Field Note',
  'Text Validation Type OR Show Slider Number',
  'Text Validation Min',
  'Text Validation Max',
  'Identifier?',
  'Branching Logic (Show field only if...)',
  'Required Field?',
  'Custom Alignment',
  'Question Number (surveys only)',
  'Matrix Group Name',
  'Matrix Ranking?',
  'Field Annotation',
];

class DictionaryError implements Exception {
  final String message;
  const DictionaryError(this.message);
  @override
  String toString() => message;
}

/// One field of a dictionary.
class DictionaryField {
  final Map<String, String> values;
  DictionaryField(Map<String, String> values) : values = {for (final c in dictionaryColumns) c: values[c] ?? ''};

  /// From a row of the API's metadata export.
  factory DictionaryField.fromApi(Map row) =>
      DictionaryField({for (final c in dictionaryColumns) c: row[c]?.toString() ?? ''});

  String get name => values['field_name']!;
  String get form => values['form_name']!;
  String get type => values['field_type']!;
  String get validation => values['text_validation_type_or_show_slider_number']!;
  String get choicesText => values['select_choices_or_calculations']!;

  /// Code → label of a radio, dropdown or checkbox field; yes/no and
  /// true/false have their fixed codes.
  Map<String, String> get choices {
    if (type == 'yesno') return const {'1': 'Yes', '0': 'No'};
    if (type == 'truefalse') return const {'1': 'True', '0': 'False'};
    if (!_choiceTypes.contains(type)) return const {};
    return parseChoiceText(choicesText);
  }

  List<String> toCsvRow() => [for (final c in dictionaryColumns) values[c]!];
}

const _choiceTypes = {'radio', 'dropdown', 'checkbox'};

/// `1, Yes | 2, No` → {1: Yes, 2: No}.
Map<String, String> parseChoiceText(String text) {
  final out = <String, String>{};
  for (final part in text.split('|')) {
    final i = part.indexOf(',');
    if (i < 0) continue;
    final code = part.substring(0, i).trim();
    if (code.isNotEmpty) out[code] = part.substring(i + 1).trim();
  }
  return out;
}

/// Reads CSV text (RFC 4180: quotes, doubled quotes, line breaks inside a
/// quoted value). A leading byte order mark is skipped.
List<List<String>> parseCsv(String text) {
  if (text.startsWith('﻿')) text = text.substring(1);
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  var i = 0;
  void endField() {
    row.add(field.toString());
    field.clear();
  }

  void endRow() {
    endField();
    if (!(row.length == 1 && row.first.isEmpty)) rows.add(row);
    row = <String>[];
  }

  while (i < text.length) {
    final ch = text[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field.write(ch);
      }
    } else if (ch == '"') {
      inQuotes = true;
    } else if (ch == ',') {
      endField();
    } else if (ch == '\r') {
      // \r\n or a lone \r ends the row.
      if (i + 1 < text.length && text[i + 1] == '\n') i++;
      endRow();
    } else if (ch == '\n') {
      endRow();
    } else {
      field.write(ch);
    }
    i++;
  }
  if (field.isNotEmpty || row.isNotEmpty) endRow();
  return rows;
}

String _csvValue(String v) =>
    v.contains(RegExp(r'[",\r\n]')) || v.startsWith(' ') || v.endsWith(' ') ? '"${v.replaceAll('"', '""')}"' : v;

String toCsv(List<List<String>> rows) => '${rows.map((r) => r.map(_csvValue).join(',')).join('\r\n')}\r\n';

/// A dictionary from REDCap's CSV (the file of the Data Dictionary page).
List<DictionaryField> dictionaryFromCsv(String text) {
  final rows = parseCsv(text);
  if (rows.isEmpty) throw const DictionaryError('The dictionary file is empty.');
  final header = rows.first.map((h) => h.trim()).toList();
  final first = header.isEmpty ? '' : header.first.toLowerCase();
  if (!(first.startsWith('variable') || first == 'field_name')) {
    throw const DictionaryError(
      'This does not look like a REDCap data dictionary: the first column should be "Variable / Field Name".',
    );
  }
  if (header.length < 6) throw const DictionaryError('The dictionary has fewer columns than REDCap\'s.');
  final out = <DictionaryField>[];
  for (final r in rows.skip(1)) {
    if (r.every((v) => v.trim().isEmpty)) continue;
    out.add(
      DictionaryField({
        for (var c = 0; c < dictionaryColumns.length; c++) dictionaryColumns[c]: c < r.length ? r[c] : '',
      }),
    );
  }
  return out;
}

String dictionaryToCsv(List<DictionaryField> fields) =>
    toCsv([dictionaryCsvHeader, for (final f in fields) f.toCsvRow()]);

enum FieldStatus {
  /// REDCap has it, compatible: left as it is.
  same,

  /// REDCap does not have it: it is added.
  missing,

  /// REDCap has a field with that name that is not compatible: never
  /// changed, the administrator decides.
  conflict,
}

class FieldDiff {
  final DictionaryField wanted;
  final DictionaryField? existing;
  final FieldStatus status;
  final List<String> reasons;
  const FieldDiff(this.wanted, this.existing, this.status, [this.reasons = const []]);
}

/// Validations that take the same values through the API (dates always go
/// as Y-M-D, whatever order the form shows).
String _validationFamily(String v) {
  if (v.startsWith('datetime_seconds')) return 'datetime_seconds';
  if (v.startsWith('datetime')) return 'datetime';
  if (v.startsWith('date')) return 'date';
  return v;
}

bool _sameType(String a, String b) => a == b || ({a, b}.containsAll(['radio', 'dropdown']));

/// Why [existing] cannot take the values study_hub writes for [wanted];
/// empty when it can. Labels and notes may differ.
List<String> incompatibilities(DictionaryField wanted, DictionaryField existing) {
  final out = <String>[];
  if (wanted.form != existing.form) {
    out.add('it is in the form "${existing.form}", not "${wanted.form}"');
  }
  if (!_sameType(wanted.type, existing.type)) {
    out.add('it is ${existing.type}, not ${wanted.type}');
  } else {
    final missingCodes = wanted.choices.keys.where((k) => !existing.choices.containsKey(k)).toList();
    if (missingCodes.isNotEmpty) out.add('it lacks the choices ${missingCodes.join(', ')}');
    if (wanted.type == 'text' && _validationFamily(wanted.validation) != _validationFamily(existing.validation)) {
      final has = existing.validation.isEmpty ? 'no validation' : existing.validation;
      out.add('it has $has, not ${wanted.validation.isEmpty ? 'none' : wanted.validation}');
    }
  }
  return out;
}

/// Each wanted field against the project's dictionary.
List<FieldDiff> compareDictionary(List<DictionaryField> existing, List<DictionaryField> wanted) {
  final byName = {for (final f in existing) f.name: f};
  return [
    for (final w in wanted)
      if (byName[w.name] == null)
        FieldDiff(w, null, FieldStatus.missing)
      else if (incompatibilities(w, byName[w.name]!) case final r when r.isNotEmpty)
        FieldDiff(w, byName[w.name], FieldStatus.conflict, r)
      else
        FieldDiff(w, byName[w.name], FieldStatus.same),
  ];
}

/// The project's dictionary with [add] inserted: every existing row stays
/// as it is and where it is. A new field goes after the last field of its
/// form, or at the end in a new form. Fields REDCap already has (by name)
/// are skipped.
List<DictionaryField> mergeDictionary(List<DictionaryField> existing, List<DictionaryField> add) {
  final names = {for (final f in existing) f.name};
  final out = [...existing];
  for (final f in add) {
    if (!names.add(f.name)) continue;
    final last = out.lastIndexWhere((e) => e.form == f.form);
    if (last < 0) {
      out.add(f);
    } else {
      out.insert(last + 1, f);
    }
  }
  return out;
}

/// Problems in a dictionary to add: names REDCap would refuse, or repeated.
List<String> invalidNames(List<DictionaryField> incoming) {
  final seen = <String>{};
  final out = <String>[];
  final valid = RegExp(r'^[a-z][a-z0-9_]*$');
  for (final f in incoming) {
    if (!valid.hasMatch(f.name)) out.add('${f.name}: not a valid REDCap field name');
    if (!seen.add(f.name)) out.add('${f.name}: repeated in the file');
  }
  return out;
}
