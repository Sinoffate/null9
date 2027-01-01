import 'package:null9/api/models.dart';

const gb = 1000000000;

Json warningJson({
  String about = 'files',
  String id = 'w1',
  String level = 'watch',
}) => {'about': about, 'id': id, 'level': level, 'at': '2026-12-30T11:00:00Z'};

/// Nightly backups that go well, with a second folder.
Json backupsJson([Json changes = const {}]) => {
  'last': '2026-12-30T02:00:00Z',
  'problem': null,
  'last_test': '2026-12-27T02:05:00Z',
  'test_problem': null,
  'copy': {'last': '2026-12-30T02:01:00Z', 'problem': null},
  'lost_files': 0,
  ...changes,
};

/// As the server writes it, for a machine whose disk for files runs full.
Json healthJson() => {
  'at': '2026-12-30T12:00:00Z',
  'files': {'used': 86 * gb, 'free': 14 * gb, 'state': 'watch'},
  'database': {'used': 59 * gb, 'free': 61 * gb, 'state': 'fine'},
  'same_disk': false,
  'memory': {'used': 7 << 30, 'free': 9 << 30, 'state': 'fine'},
  'processor': {'used': 12.4, 'state': 'fine'},
  'network': {
    'sent': 750000,
    'received': 90000,
    'most': 5000000,
    'state': 'fine',
  },
  'backups': backupsJson(),
  'calls': {'people': 7, 'streams': 2},
  'warnings': [warningJson()],
};
