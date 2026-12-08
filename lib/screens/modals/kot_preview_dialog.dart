import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../models/kot_model.dart';
import '../../providers/pos_provider.dart';
import '../../models/order_model.dart';
import '../../widgets/custom_badge.dart';

class KOTPreviewDialog extends StatefulWidget {
  final RestaurantOrder order;

  const KOTPreviewDialog({super.key, required this.order});

  static Future<KitchenOrderTicket?> show(
    BuildContext context, {
    required RestaurantOrder order,
  }) {
    return showDialog<KitchenOrderTicket>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => KOTPreviewDialog(order: order),
    );
  }

  @override
  State<KOTPreviewDialog> createState() => _KOTPreviewDialogState();
}

class _KOTPreviewDialogState extends State<KOTPreviewDialog> {
  bool _sending = false;
  String? _message;

  Future<void> _submit(PosProvider provider, bool checkStatus) async {
    setState(() {
      _sending = true;
      _message = null;
    });
    final result = await provider.submitKOT(
      widget.order.id,
      checkStatus: checkStatus,
    );
    if (!mounted) return;
    final ticket = result.ticket;
    if (ticket != null) {
      setState(() => _sending = false);
      Navigator.of(context).pop(ticket);
      return;
    }
    setState(() {
      _sending = false;
      _message = result.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PosProvider>();
    final activeOrder = provider.orderById(widget.order.id) ?? widget.order;
    final pending = provider.hasPendingKot(widget.order.id);

    final unsentItems = activeOrder.items
        .where((i) => !i.isKOTSent && !i.isCancelled)
        .toList();

    return PopScope(
      canPop: !_sending,
      child: Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SizedBox(
            width: 560,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: AppColors.primaryGreenLight,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                Icons.receipt_outlined,
                                color: AppColors.primaryGreen,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'KOT Ticket Preview',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 16,
                                  ),
                                ),
                                Text(
                                  [
                                    activeOrder.tableNumber != null
                                        ? 'Table ${activeOrder.tableNumber}'
                                        : activeOrder.orderTypeLabel,
                                    if (activeOrder.waiterName != null)
                                      activeOrder.waiterName!,
                                  ].join(' · '),
                                  style: const TextStyle(
                                    color: AppColors.textMuted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        IconButton(
                          tooltip: 'Close',
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: _sending
                              ? null
                              : () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (!pending)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.creamSubtle,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.borderLight),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'ITEMS TO DISPATCH TO KITCHEN:',
                              style: TextStyle(
                                color: AppColors.textLight,
                                fontWeight: FontWeight.w700,
                                fontSize: 11,
                              ),
                            ),
                            const Divider(
                              color: AppColors.borderLight,
                              height: 16,
                            ),
                            for (OrderItem item in unsentItems) ...[
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${item.quantity} × ',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 14,
                                        color: AppColors.primaryGreen,
                                      ),
                                    ),
                                    VegMark(
                                      isVeg: item.menuItem.isVeg,
                                      size: 12,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            item.displayName,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 13,
                                            ),
                                          ),
                                          if (item.selectedModifiers.isNotEmpty)
                                            Text(
                                              '+ ${item.selectedModifiers.map((m) => m.name).join(", ")}',
                                              style: const TextStyle(
                                                color: AppColors.textMuted,
                                                fontSize: 11,
                                              ),
                                            ),
                                          if (item.itemNote != null)
                                            Text(
                                              'Note: "${item.itemNote}"',
                                              style: const TextStyle(
                                                color: AppColors.primaryGreen,
                                                fontSize: 11,
                                                fontStyle: FontStyle.italic,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            if (activeOrder.orderNote != null &&
                                activeOrder.orderNote!.isNotEmpty) ...[
                              const Divider(
                                color: AppColors.borderLight,
                                height: 16,
                              ),
                              Text(
                                'General Note: ${activeOrder.orderNote}',
                                style: const TextStyle(
                                  color: AppColors.saffronAmber,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    if (pending && !_sending || _message != null)
                      Text(
                        _message ??
                            'The kitchen ticket was not confirmed. Check its status before sending again.',
                        style: const TextStyle(color: AppColors.nonVegRed),
                      ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 14,
                              ),
                            ),
                            onPressed: _sending
                                ? null
                                : () => Navigator.of(context).pop(),
                            child: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('Back to cart', maxLines: 1),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        // The primary action gets more width and never wraps.
                        Expanded(
                          flex: 3,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 14,
                              ),
                            ),
                            onPressed:
                                _sending || (!pending && unsentItems.isEmpty)
                                ? null
                                : () => _submit(provider, pending),
                            icon: const Icon(Icons.send_rounded, size: 18),
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                _sending
                                    ? (pending
                                          ? 'Waiting for server…'
                                          : 'Sending…')
                                    : pending
                                    ? 'Check KOT status'
                                    : 'Send to kitchen',
                                maxLines: 1,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
