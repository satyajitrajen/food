import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/format.dart';
import '../../core/theme/app_theme.dart';
import '../../models/kot_model.dart';
import '../../models/order_model.dart';
import '../../providers/pos_provider.dart';

class KOTSentDialog extends StatelessWidget {
  final KitchenOrderTicket kot;
  final VoidCallback onAddMoreItems;
  final VoidCallback onViewOrder;
  final VoidCallback onGoToTables;

  const KOTSentDialog({
    super.key,
    required this.kot,
    required this.onAddMoreItems,
    required this.onViewOrder,
    required this.onGoToTables,
  });

  static void show(
    BuildContext context, {
    required KitchenOrderTicket kot,
    required VoidCallback onAddMoreItems,
    required VoidCallback onViewOrder,
    required VoidCallback onGoToTables,
  }) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => KOTSentDialog(
        kot: kot,
        onAddMoreItems: onAddMoreItems,
        onViewOrder: onViewOrder,
        onGoToTables: onGoToTables,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Both the acknowledged snapshot and any later updates are server tickets.
    final provider = context.watch<PosProvider>();
    final live = provider.kots.firstWhere(
      (k) => identical(k, kot) || k.id == kot.id,
      orElse: () => kot,
    );

    // Close and Add More both stay on the current order/POS.
    void closeLikeAddMore() {
      Navigator.of(context).pop();
      onAddMoreItems();
    }

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SizedBox(
          width: 460,
          child: Stack(
            children: [
              SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: const BoxDecoration(
                        color: AppColors.vegGreenBg,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.check_circle_rounded,
                        color: AppColors.vegGreen,
                        size: 32,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      live.canPrint
                          ? 'KOT Sent to Kitchen!'
                          : 'KOT No Longer Active',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 20,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${live.kotNumber} · ${live.tableNumber != null ? 'Table ${live.tableNumber}' : live.orderType.label}',
                      style: const TextStyle(
                        color: AppColors.primaryGreen,
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      live.canPrint
                          ? '${plural(live.totalQuantity, 'item')} dispatched to kitchen station.'
                          : 'The original ticket was sent but no longer has items to print.',
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (live.canPrint)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          provider.kotPrintMessage(live.id),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    const SizedBox(height: 16),
                    if (live.canPrint)
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: provider.kotPrinting(live.id)
                              ? null
                              : () => provider.reprintKot(live),
                          icon: const Icon(Icons.print, size: 18),
                          label: const Text('Reprint KOT'),
                        ),
                      ),
                    const SizedBox(height: 10),
                    // Action buttons — the dialog pops itself; each callback
                    // navigates distinctly (order details vs floor tables).
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: closeLikeAddMore,
                        child: const Text(
                          'Add More',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.primaryGreen,
                        ),
                        onPressed: () {
                          Navigator.of(context).pop();
                          onViewOrder();
                        },
                        icon: const Icon(Icons.receipt_long, size: 18),
                        label: const Text('View Order'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: () {
                          Navigator.of(context).pop();
                          onGoToTables();
                        },
                        child: const Text('Floor Tables'),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                top: 4,
                right: 4,
                child: IconButton(
                  tooltip: 'Close',
                  onPressed: closeLikeAddMore,
                  icon: const Icon(Icons.close, size: 20),
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
