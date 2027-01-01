import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// What can be written into a field of a form.
enum FieldKind {
  line('line', 'One line'),
  lines('lines', 'Several lines'),
  choice('choice', 'A choice'),
  yesNo('yes_no', 'Yes or no'),
  file('file', 'A file');

  const FieldKind(this.code, this.words);

  /// What the server calls it.
  final String code;
  final String words;

  bool get isWritten => this == line || this == lines;

  static FieldKind? find(Object? code) =>
      values.where((kind) => kind.code == code).firstOrNull;
}

/// What the list of channels says about a form.
typedef FormTitle = ({String id, int version, String name});

FormTitle readFormTitle(Json json) => (
  id: json['id'] as String,
  version: json['version'] as int,
  name: json['name'] as String,
);

/// One thing that a form asks for.
@immutable
class AskedField {
  const AskedField({
    this.id = '',
    required this.kind,
    required this.name,
    this.hint = '',
    this.isRequired = false,
    this.choices = const [],
  });

  AskedField.fromJson(Json json)
    : id = json['id'] as String,
      kind = FieldKind.find(json['kind'])!,
      name = json['name'] as String,
      hint = json['hint'] as String,
      isRequired = json['required'] as bool,
      choices = [...(json['choices'] as List).cast<String>()];

  /// Empty for one that the server does not know yet.
  final String id;
  final FieldKind kind;
  final String name;

  /// Empty for none.
  final String hint;

  /// Whether it has to be filled in.
  final bool isRequired;

  /// What to choose from. Empty for the other kinds.
  final List<String> choices;

  /// Whether [value], which someone gave to an earlier version of this, still fits.
  bool takes(Object value) => switch ((kind, value)) {
    (FieldKind.yesNo, bool()) => true,
    (FieldKind.choice, final String text) => choices.contains(text),
    (FieldKind.line, final String text) => !text.contains('\n'),
    (FieldKind.lines, String()) => true,
    _ => false,
  };

  Json toJson() => {
    if (id.isNotEmpty) 'id': id,
    'kind': kind.code,
    'name': name,
    'hint': hint,
    'required': isRequired,
    if (kind == FieldKind.choice) 'choices': choices,
  };
}

/// A form of a text channel.
@immutable
class ChannelForm {
  const ChannelForm({
    this.id = '',
    this.version = 0,
    required this.name,
    required this.fields,
  });

  ChannelForm.fromJson(Json json)
    : id = json['id'] as String,
      version = json['version'] as int,
      name = json['name'] as String,
      fields = listOf(json['fields'], AskedField.fromJson);

  static const mostPerChannel = 3;
  static const mostFields = 10;
  static const mostChoices = 20;

  /// Empty for one that the server does not know yet.
  final String id;

  /// Grows with each change.
  final int version;
  final String name;
  final List<AskedField> fields;

  Json toJson() => {
    if (id.isNotEmpty) 'version': version,
    'name': name,
    'fields': [for (final field in fields) field.toJson()],
  };
}

/// Forms to start from. Every part of them can be changed.
const readyForms = [
  (
    about: 'What, version, steps, what was expected',
    form: ChannelForm(
      name: 'Bug report',
      fields: [
        AskedField(
          kind: FieldKind.line,
          name: 'What is wrong?',
          hint: 'In a few words',
          isRequired: true,
        ),
        AskedField(
          kind: FieldKind.line,
          name: 'Version',
          hint: 'And the system, such as Windows or Android',
          isRequired: true,
        ),
        AskedField(
          kind: FieldKind.lines,
          name: 'Steps',
          hint: 'What you did, one thing on each line',
          isRequired: true,
        ),
        AskedField(
          kind: FieldKind.lines,
          name: 'What did you expect?',
          hint: 'What should have happened instead',
          isRequired: true,
        ),
        AskedField(kind: FieldKind.yesNo, name: 'Does it happen every time?'),
        AskedField(kind: FieldKind.file, name: 'A log or a picture'),
      ],
    ),
  ),
  (
    about: 'What, why, and how urgent it is',
    form: ChannelForm(
      name: 'Request',
      fields: [
        AskedField(
          kind: FieldKind.line,
          name: 'What would you like?',
          hint: 'In a few words',
          isRequired: true,
        ),
        AskedField(
          kind: FieldKind.lines,
          name: 'Why?',
          hint: 'What it would make easier or better',
          isRequired: true,
        ),
        AskedField(
          kind: FieldKind.choice,
          name: 'How urgent is it?',
          choices: ['It can wait', 'Soon would be good', 'Something is stuck'],
        ),
      ],
    ),
  ),
];

/// A filled in form on its way to the server. Each answer is a text, a yes or no, or the id
/// of a file, by the id of its field.
typedef FilledIn = ({String id, int version, Map<String, Object> answers});

/// A filled in form in a message, with the names that everything had then.
@immutable
class FilledForm {
  const FilledForm(this.name, this.answers);

  FilledForm.fromJson(Json json)
    : name = json['name'] as String,
      answers = listOf(json['answers'], FormAnswer.fromJson);

  final String name;

  /// Without the fields that were left empty.
  final List<FormAnswer> answers;

  /// The files of the message that are answers.
  Set<Object> get fileIds => {
    for (final answer in answers)
      if (answer.kind == FieldKind.file) answer.value,
  };
}

@immutable
class FormAnswer {
  const FormAnswer(this.name, this.kind, this.value);

  FormAnswer.fromJson(Json json)
    : name = json['name'] as String,
      kind = FieldKind.find(json['kind']),
      value = json['value'] as Object;

  final String name;

  /// Null for one that only a newer app knows.
  final FieldKind? kind;
  final Object value;

  String get text => switch (value) {
    true => 'Yes',
    false => 'No',
    final value => '$value',
  };
}
