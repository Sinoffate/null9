import 'dart:convert';

import '../api/models.dart';
import '../random_id.dart';
import '../state/settings.dart';
import 'channel_form.dart';

/// What someone wrote into a form that is not sent yet.
class FormDraft {
  FormDraft() : began = DateTime.now(), nonce = randomId();

  FormDraft._fromJson(Json json)
    : version = json['version'] as int,
      began = DateTime.parse(json['began'] as String).toLocal(),
      nonce = json['nonce'] as String,
      names = (json['names'] as Json).cast(),
      values = (json['values'] as Json).cast(),
      lost = [
        for (final one in (json['lost'] as List).cast<Json>())
          (name: one['name'] as String, text: one['text'] as String),
      ];

  /// Of the form that this was last shown in. 0 for none.
  int version = 0;
  final DateTime began;

  /// Lets the server recognise the message when it is sent again.
  String nonce;

  /// What the fields were called then, by their ids.
  Map<String, String> names = {};

  /// A text, or true or false, by the id of the field. Files are not kept here.
  Map<String, Object> values = {};

  /// What no field has room for any more.
  List<({String name, String text})> lost = [];

  bool get isEmpty => values.isEmpty && lost.isEmpty;

  /// Notes what was written into a field, or that it is empty now.
  void write(String fieldId, Object? value) {
    if (value == null || value is String && value.trim().isEmpty) {
      values.remove(fieldId);
    } else {
      values[fieldId] = value;
    }
    changed();
  }

  /// It is another message than the one that may have reached the server.
  void changed() => nonce = randomId();

  /// Goes on in [form] as it is now, or in none if it is gone. What still fits stays where it
  /// is. Answers what the fields are called that are new since then.
  List<String> moveTo(ChannelForm? form) {
    final fields = {
      for (final field in form?.fields ?? <AskedField>[]) field.id: field,
    };
    for (final MapEntry(key: id, :value) in values.entries.toList()) {
      if (fields[id]?.takes(value) ?? false) continue;
      values.remove(id);
      lost.add((
        name: names[id] ?? '',
        text: switch (value) {
          true => 'Yes',
          false => 'No',
          _ => '$value',
        },
      ));
    }
    final fresh = [
      if (names.isNotEmpty)
        for (final field in fields.values)
          if (!names.containsKey(field.id)) field.name,
    ];
    if (form != null && form.version != version) {
      version = form.version;
      names = {for (final field in form.fields) field.id: field.name};
      changed();
    }
    return fresh;
  }

  Json toJson() => {
    'version': version,
    'began': began.toUtc().toIso8601String(),
    'nonce': nonce,
    'names': names,
    'values': values,
    'lost': [
      for (final one in lost) {'name': one.name, 'text': one.text},
    ],
  };
}

String _prefix(String accountId) => 'form.$accountId.';

/// The forms that people began on this device.
extension FormDrafts on Settings {
  /// Null if there is none, or it can't be read.
  FormDraft? formDraft(String accountId, String formId) {
    final text = choice<String>('${_prefix(accountId)}$formId');
    if (text == null) return null;
    try {
      return FormDraft._fromJson(jsonDecode(text) as Json);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  /// Keeps [draft], or forgets what was kept if it is null or empty.
  void saveFormDraft(String accountId, String formId, FormDraft? draft) =>
      setChoice(
        '${_prefix(accountId)}$formId',
        draft == null || draft.isEmpty ? null : jsonEncode(draft),
      );

  void forgetFormDrafts(String accountId) => dropChoices(_prefix(accountId));
}
