// Parity probe: prints the wire form of every new domain method for a given
// database, so it can be diffed against the C workers' answers.
//
//   dart --packages=.dart_tool/package_config.json tool/parity_probe.dart <db>
import 'dart:convert';
import 'dart:io';

import 'package:screenguard/api/dispatch.dart';
import 'package:screenguard/api/transport.dart';
import 'package:screenguard/api/wire.dart';
import 'package:screenguard/services/db.dart';

void main(List<String> args) {
  final path = args.isNotEmpty ? args[0] : '/tmp/opencode/parity.db';
  final db = DatabaseService();
  db.init(path: path);
  final dispatch = ScreenGuardDispatch(db: db);
  final t = InProcessTransport(dispatch);

  final now = DateTime.now();
  final from = DateTime(now.year, now.month, now.day)
      .subtract(const Duration(days: 6));
  final to = DateTime(now.year, now.month, now.day);

  final calls = <String, List<Object?>>{
    'policy getFocusProfiles': ['policy', 'getFocusProfiles', <String, Object?>{}],
    'policy getActiveFocusProfileId': [
      'policy',
      'getActiveFocusProfileId',
      <String, Object?>{}
    ],
    'policy getFocusProfileApps': [
      'policy',
      'getFocusProfileApps',
      {'profileId': 1}
    ],
    'usage dailyTotals': [
      'usage',
      'dailyTotals',
      {'days': 7}
    ],
    'usage dailyTotals(0)': [
      'usage',
      'dailyTotals',
      {'days': 0}
    ],
    'usage totalForRange': [
      'usage',
      'totalForRange',
      {
        'from': from.millisecondsSinceEpoch,
        'to': to.millisecondsSinceEpoch,
      }
    ],
    'usage perAppForRange': [
      'usage',
      'perAppForRange',
      {
        'from': from.millisecondsSinceEpoch,
        'to': to.millisecondsSinceEpoch,
        'limit': 10,
      }
    ],
    'usage completedFocusSessionsInRange': [
      'usage',
      'completedFocusSessionsInRange',
      {
        'from': from.millisecondsSinceEpoch,
        'to': to.millisecondsSinceEpoch,
      }
    ],
  };

  final out = <String, Object?>{};
  for (final entry in calls.entries) {
    try {
      out[entry.key] = t.call(entry.value[0] as String,
          entry.value[1] as String, entry.value[2] as Map<String, Object?>);
    } catch (e) {
      out[entry.key] = {'error': e.toString()};
    }
  }

  // The wire form is what the broker would return.
  final wire = <String, Object?>{};
  for (final entry in out.entries) {
    wire[entry.key] = jsonDecode(encodeWire(entry.value));
  }
  stdout.write(const JsonEncoder.withIndent('  ').convert(wire));
  stdout.write('\n');
  db.db.dispose();
}
