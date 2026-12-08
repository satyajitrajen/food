import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/drafts/order_draft.dart';
import '../../core/format.dart';
import '../../core/theme/app_theme.dart';
import '../../models/menu_model.dart';
import '../../providers/pos_provider.dart';
import '../running_orders/running_order_detail_screen.dart';

/// Local takeaway draft that survives disconnect / restart. Billing still needs
/// the server after reconnect.
class OfflineOrderDraftScreen extends StatefulWidget {
  const OfflineOrderDraftScreen({super.key});

  @override
  State<OfflineOrderDraftScreen> createState() =>
      _OfflineOrderDraftScreenState();
}

class _OfflineOrderDraftScreenState extends State<OfflineOrderDraftScreen> {
  OrderDraft _draft = const OrderDraft();
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reload());
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final draft = await context.read<PosProvider>().loadOfflineDraft();
      if (!mounted) return;
      setState(() {
        _draft = draft;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _persist(OrderDraft draft) async {
    setState(() {
      _draft = draft;
      _busy = true;
      _error = null;
    });
    try {
      await context.read<PosProvider>().saveOfflineDraft(draft);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add(MenuItem item) async {
    if (_draft.attempt != null || !canDraftItem(item)) return;
    if (_draft.lines.length >= draftMaxLines &&
        !_draft.lines.any((l) => l.menuItemId == item.id)) {
      setState(() => _error = 'A draft can hold at most $draftMaxLines items.');
      return;
    }
    final lines = [..._draft.lines];
    final idx = lines.indexWhere((l) => l.menuItemId == item.id);
    if (idx >= 0) {
      final next = lines[idx].quantity + 1;
      if (next > draftMaxQuantity) {
        setState(() => _error = 'Quantity must be 1–$draftMaxQuantity.');
        return;
      }
      lines[idx] = lines[idx].withQuantity(next);
    } else {
      lines.add(DraftLine.fromMenu(item, 1));
    }
    await _persist(OrderDraft(lines: lines));
  }

  Future<void> _setQty(DraftLine line, int qty) async {
    if (_draft.attempt != null) return;
    final lines = [..._draft.lines];
    final idx = lines.indexWhere((l) => l.menuItemId == line.menuItemId);
    if (idx < 0) return;
    if (qty < 1) {
      lines.removeAt(idx);
    } else if (qty > draftMaxQuantity) {
      setState(() => _error = 'Quantity must be 1–$draftMaxQuantity.');
      return;
    } else {
      lines[idx] = line.withQuantity(qty);
    }
    await _persist(OrderDraft(lines: lines));
  }

  Future<void> _discard() async {
    if (_draft.attempt != null) return;
    await _persist(const OrderDraft());
  }

  Future<void> _submit() async {
    if (_busy || _draft.lines.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final order =
          await context.read<PosProvider>().submitOfflineDraft(_draft);
      if (!mounted) return;
      final nav = Navigator.of(context);
      final route = MaterialPageRoute(
        builder: (_) => RunningOrderDetailScreen(order: order),
      );
      if (nav.canPop()) {
        await nav.pushReplacement(route);
      } else {
        await nav.push(route);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      await _reload();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PosProvider>();
    final online = !provider.isOfflineMode;
    final catalog = provider.menuItems.where(canDraftItem).take(40).toList();
    final locked = _draft.attempt != null;

    return Scaffold(
      backgroundColor: AppColors.creamBg,
      appBar: AppBar(
        title: const Text('Offline order draft',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
        backgroundColor: Colors.white,
        elevation: 0,
        actions: [
          if (_draft.lines.isNotEmpty && !locked)
            TextButton(onPressed: _busy ? null : _discard, child: const Text('Discard')),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.borderLight),
                  ),
                  child: Text(
                    online
                        ? 'Connection is back. Review the draft, then submit to create a takeaway order. Payment still needs the server.'
                        : 'No connection. Save a simple takeaway draft here. It stays on this device for the signed-in staff member until you reconnect and submit.',
                    style: const TextStyle(
                        color: AppColors.textMuted, height: 1.35),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!, style: const TextStyle(color: AppColors.danger)),
                ],
                if (locked) ...[
                  const SizedBox(height: 10),
                  const Text(
                    'A previous submit may still be in progress. Tap Submit again after reconnecting — duplicate create is blocked.',
                    style: TextStyle(color: AppColors.warning),
                  ),
                ],
                const SizedBox(height: 16),
                const Text('Draft lines',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                const SizedBox(height: 8),
                if (_draft.lines.isEmpty)
                  const Text('No items yet.',
                      style: TextStyle(color: AppColors.textMuted))
                else
                  for (final line in _draft.lines)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(line.name,
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text(formatInr(line.unitPaise / 100.0)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            onPressed: locked || _busy
                                ? null
                                : () => _setQty(line, line.quantity - 1),
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                          Text('${line.quantity}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w800)),
                          IconButton(
                            onPressed: locked || _busy
                                ? null
                                : () => _setQty(line, line.quantity + 1),
                            icon: const Icon(Icons.add_circle_outline),
                          ),
                        ],
                      ),
                    ),
                if (!locked) ...[
                  const SizedBox(height: 16),
                  const Text('Add simple items',
                      style:
                          TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  const SizedBox(height: 4),
                  const Text(
                    'Items with variants or required add-ons stay on the regular menu once you are online.',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  if (catalog.isEmpty)
                    const Text(
                      'No cached simple menu items on this terminal yet.',
                      style: TextStyle(color: AppColors.textMuted),
                    )
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final item in catalog)
                          ActionChip(
                            label: Text(
                                '${item.name} · ${formatInr(item.price)}'),
                            onPressed: _busy ? null : () => _add(item),
                          ),
                      ],
                    ),
                ],
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: !online ||
                          _busy ||
                          _draft.lines.isEmpty ||
                          !provider.canTakeOrders
                      ? null
                      : _submit,
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: Text(
                    !online
                        ? 'Reconnect to submit'
                        : locked
                            ? 'Retry submit'
                            : 'Submit draft as takeaway order',
                  ),
                ),
              ],
            ),
    );
  }
}
