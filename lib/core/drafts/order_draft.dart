import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../../models/menu_model.dart';
import '../sync/order_intent.dart';
import 'order_draft_storage_web.dart'
    if (dart.library.io) 'order_draft_storage_io.dart' as storage;

const draftMaxLines = 100;
const draftMaxQuantity = 999;
const draftMaxItemId = 128;
final _attemptPattern = RegExp(r'^intent-v1-[0-9a-f]{32}$');

bool canDraftItem(MenuItem item) =>
    item.isAvailable &&
    !item.hasVariants &&
    !item.hasModifiers &&
    item.id.isNotEmpty &&
    item.id.runes.length <= draftMaxItemId &&
    item.id.trim() == item.id;

class DraftLine {
  const DraftLine(this.menuItemId, this.name, this.unitPaise, this.quantity);

  factory DraftLine.fromMenu(MenuItem item, int quantity) =>
      DraftLine(item.id, item.name, (item.price * 100).round(), quantity);

  final String menuItemId;
  final String name;
  final int unitPaise;
  final int quantity;

  DraftLine withQuantity(int value) =>
      DraftLine(menuItemId, name, unitPaise, value);

  Map<String, Object> get request => {
    'menu_item_id': menuItemId,
    'reviewed_unit_paise': unitPaise,
    'quantity': quantity,
  };

  Map<String, Object> get _json => {...request, 'name': name};
}

class OrderDraft {
  const OrderDraft({this.lines = const [], this.attempt});

  final List<DraftLine> lines;
  final String? attempt;

  OrderDraft beginSubmission() {
    if (attempt != null || lines.isEmpty) throw StateError('Draft not editable');
    final random = Random.secure();
    final key = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return OrderDraft(lines: lines, attempt: 'intent-v1-$key');
  }

  String encode() => jsonEncode({
    'version': 1,
    'lines': lines.map((line) => line._json).toList(),
    'attempt': attempt,
  });

  factory OrderDraft.decode(String raw) {
    final record = jsonDecode(raw) as Map<String, dynamic>;
    if (record['version'] != 1) throw const FormatException('Unknown draft version');
    final attempt = record['attempt'] as String?;
    if (attempt != null && !_attemptPattern.hasMatch(attempt)) {
      throw const FormatException('Invalid draft attempt');
    }
    final rows = record['lines'] as List;
    if (rows.length > draftMaxLines || (attempt != null && rows.isEmpty)) {
      throw const FormatException('Invalid draft size');
    }
    final ids = <String>{};
    final lines = rows.map((row) {
      final id = row['menu_item_id'] as String;
      final price = row['reviewed_unit_paise'] as int;
      final quantity = row['quantity'] as int;
      if (id.isEmpty || id.runes.length > draftMaxItemId || id.trim() != id ||
          !ids.add(id) || price < 0 || quantity < 1 || quantity > draftMaxQuantity) {
        throw const FormatException('Invalid draft line');
      }
      return DraftLine(id, row['name'] as String, price, quantity);
    }).toList(growable: false);
    return OrderDraft(lines: lines, attempt: attempt);
  }
}

/// One local takeaway draft for each signed-in staff member at an outlet.
/// Stores catalog snapshots and a recovery key only, never payment/guest data.
class OrderDraftStore {
  const OrderDraftStore();

  String _key(OrderIntentScope scope) =>
      'hishobkr_draft_v1_${sha256.convert(utf8.encode(jsonEncode([
        scope.orgId, scope.outletId, scope.actorId,
      ])))}';

  Future<OrderDraft> read(OrderIntentScope scope) async {
    final raw = await storage.read(_key(scope));
    return raw == null ? const OrderDraft() : OrderDraft.decode(raw);
  }

  Future<void> write(OrderIntentScope scope, OrderDraft draft) =>
      storage.write(_key(scope), draft.encode());
}
