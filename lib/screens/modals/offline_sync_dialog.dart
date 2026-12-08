import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/format.dart';
import '../../core/sync/order_intent.dart';
import '../../core/theme/app_theme.dart';
import '../../models/kot_model.dart';
import '../../providers/pos_provider.dart';

/// Connection status for this terminal: is the server reachable, when it
/// last saved a change, and outcomes that still need to be confirmed.
class OfflineSyncDialog extends StatefulWidget {
  const OfflineSyncDialog({super.key});

  static void show(BuildContext context) {
    showDialog(context: context, builder: (ctx) => const OfflineSyncDialog());
  }

  @override
  State<OfflineSyncDialog> createState() => _OfflineSyncDialogState();
}

class _OfflineSyncDialogState extends State<OfflineSyncDialog> {
  bool _syncing = false;
  final Set<({OrderIntentKind kind, String orderId})> _checking = {};

  Future<void> _checkIntent(
    PosProvider provider,
    ({OrderIntentKind kind, String orderId}) intent,
  ) async {
    setState(() => _checking.add(intent));
    String? message;
    KitchenOrderTicket? kot;
    switch (intent.kind) {
      case OrderIntentKind.payment:
        final result = await provider.recoverPayment(intent.orderId);
        message = result.error ?? 'The original payment was recorded.';
      case OrderIntentKind.refund:
        final result = await provider.recoverRefund(intent.orderId);
        message = result.message ?? 'The original refund was recorded.';
      case OrderIntentKind.kot:
        final result = await provider.submitKOT(
          intent.orderId,
          checkStatus: true,
        );
        kot = result.ticket;
        message =
            result.message ??
            (kot!.canPrint
                ? '${kot.kotNumber} was sent to the kitchen.'
                : '${kot.kotNumber} was sent but no longer has items to print.');
    }
    if (!mounted) return;
    setState(() => _checking.remove(intent));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        action: kot?.canPrint != true
            ? null
            : SnackBarAction(
                label: 'Reprint KOT',
                onPressed: () async {
                  final ticket = kot!;
                  await provider.reprintKot(ticket);
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(provider.kotPrintMessage(ticket.id)),
                    ),
                  );
                },
              ),
      ),
    );
  }

  Future<void> _sync(PosProvider provider) async {
    setState(() => _syncing = true);
    final messenger = ScaffoldMessenger.of(context);
    final ok = await provider.triggerSync();
    if (!mounted) return;
    setState(() => _syncing = false);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Connected. Data refreshed from the server.'
              : 'Server not reachable. Nothing can be saved until it is.',
        ),
        backgroundColor: ok ? AppColors.success : AppColors.warning,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PosProvider>();
    final offline = provider.isOfflineMode;
    final pending = provider.pendingSyncCount;
    final rejections = provider.syncRejections;
    final lastSync = provider.lastSyncAt;

    final String headline;
    final Color tone;
    final IconData icon;
    if (offline) {
      headline = 'No connection';
      tone = AppColors.warning;
      icon = Icons.cloud_off_outlined;
    } else if (pending > 0) {
      headline = 'Saving…';
      tone = AppColors.warning;
      icon = Icons.cloud_sync_outlined;
    } else {
      headline = 'Connected';
      tone = AppColors.success;
      icon = Icons.cloud_done_outlined;
    }

    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 8, 0),
      title: Row(
        children: [
          Icon(icon, color: tone),
          const SizedBox(width: 10),
          Expanded(child: Text(headline)),
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _row('Server', offline ? 'Not reachable' : 'Connected'),
              _row('Live updates', provider.realtimeConnected ? 'On' : 'Off'),
              _row(
                'Last saved',
                lastSync == null ? 'Not yet' : formatDateTime(lastSync),
              ),
              if (offline) ...[
                const SizedBox(height: 12),
                _notice(
                  'New changes require a connection. Changes sent just before '
                  'the connection dropped may still have reached the server.',
                  AppColors.warningBg,
                ),
              ],
              if (provider.unresolvedOrderIntents.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Text(
                  'Needs confirmation',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                for (final intent in provider.unresolvedOrderIntents)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${_opLabel(intent.kind.opType)} · '
                          '${provider.orderById(intent.orderId)?.orderNumber ?? intent.orderId}',
                        ),
                      ),
                      TextButton(
                        onPressed: _checking.contains(intent)
                            ? null
                            : () => _checkIntent(provider, intent),
                        child: Text(
                          _checking.contains(intent)
                              ? 'Checking…'
                              : 'Check status',
                        ),
                      ),
                    ],
                  ),
              ],
              if (rejections.isNotEmpty) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Recent save messages',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    TextButton(
                      onPressed: provider.clearSyncRejections,
                      child: const Text('Clear'),
                    ),
                  ],
                ),
                for (final r in rejections.take(8))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      '${formatTime(r.at)} · ${_opLabel(r.opType)}: ${r.message}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.danger,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        FilledButton.icon(
          onPressed: _syncing ? null : () => _sync(provider),
          icon: _syncing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.sync, size: 18),
          label: Text(_syncing ? 'Checking…' : 'Refresh'),
        ),
      ],
    );
  }

  Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(color: AppColors.textMuted),
          ),
        ),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
      ],
    ),
  );

  Widget _notice(String text, Color bg) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(text, style: const TextStyle(fontSize: 13)),
  );

  static String _opLabel(String type) {
    const labels = {
      'order.create': 'New order',
      'order.add_item': 'Add item',
      'order.pay': 'Payment',
      'order.refund': 'Refund',
      'kot.fire': 'Kitchen ticket',
      'order.patch': 'Order update',
      'shift.open': 'Open shift',
      'shift.close': 'Close shift',
      'expense.create': 'Expense',
      'settings.update': 'Settings',
    };
    return labels[type] ?? type;
  }
}
