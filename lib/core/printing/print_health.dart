import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/kot_model.dart';

enum PrinterStation {
  billing('Billing'),
  kitchen('Kitchen');

  const PrinterStation(this.label);
  final String label;
}

enum StationTestState { notTested, sending, handedOff, failed }

typedef StationTestResult = ({StationTestState state, String? detail});

enum KitchenPaperState {
  unavailable,
  serverPending,
  notAttempted,
  sending,
  failed,
  unconfirmed,
  confirmed,
}

/// Local evidence only. A successful transport cannot confirm a paper copy.
/// The write-ahead unconfirmed state survives an interruption during sending.
class KitchenPaperJournal {
  KitchenPaperJournal(this._prefs);

  final SharedPreferences _prefs;

  static String key(List<String> stationScope, String ticketId) =>
      'foodpos.kitchen-paper.v1.${_digest([...stationScope, ticketId])}';

  // Names, notes and modifiers are immutable server snapshots; the kitchen
  // ticket's quantities and remaining lines can change after a cancellation.
  static String revision(KitchenOrderTicket ticket) => _digest(
    (ticket.items
          .where((i) => !i.isCancelled && i.quantity > 0)
          .map((i) => jsonEncode([i.id, i.quantity]))
          .toList()
        ..sort()),
  );

  static String _digest(List<String> values) =>
      sha256.convert(utf8.encode(jsonEncode(values))).toString();

  bool hasAttempt(String key) => _prefs.containsKey(key);

  KitchenPaperState state(String key, String revision) {
    final value = _prefs.getString(key);
    if (value == null || !value.startsWith('$revision:')) {
      return KitchenPaperState.notAttempted;
    }
    return switch (value.substring(revision.length + 1)) {
      'failed' => KitchenPaperState.failed,
      'confirmed' => KitchenPaperState.confirmed,
      _ => KitchenPaperState.unconfirmed,
    };
  }

  Future<void> save(String key, String revision, KitchenPaperState state) async {
    final saved = await _prefs.setString(key, '$revision:${state.name}');
    if (!saved) throw StateError('Could not save kitchen paper status');
  }
}
