import 'package:flutter_test/flutter_test.dart';
import 'package:food_pos/core/drafts/order_draft.dart';
import 'package:food_pos/models/menu_model.dart';

void main() {
  test('simple available items can enter a draft', () {
    final ok = MenuItem(
      id: 'm1',
      name: 'Tea',
      category: 'Drinks',
      price: 20,
      isVeg: true,
      imageUrl: '',
    );
    final options = MenuItem(
      id: 'm2',
      name: 'Pizza',
      category: 'Mains',
      price: 200,
      isVeg: true,
      imageUrl: '',
      variants: [ProductVariant(id: 'v1', name: 'Reg', price: 200)],
    );
    expect(canDraftItem(ok), isTrue);
    expect(canDraftItem(options), isFalse);
  });

  test('draft round-trips and locks an attempt key for submit', () {
    final draft = OrderDraft(lines: [
      const DraftLine('m1', 'Tea', 2000, 2),
    ]).beginSubmission();
    expect(draft.attempt, startsWith('intent-v1-'));
    final again = OrderDraft.decode(draft.encode());
    expect(again.lines.single.quantity, 2);
    expect(again.attempt, draft.attempt);
    expect(again.lines.single.request['reviewed_unit_paise'], 2000);
  });

  test('invalid draft JSON is rejected', () {
    expect(
      () => OrderDraft.decode('{"version":2,"lines":[]}'),
      throwsFormatException,
    );
  });
}
