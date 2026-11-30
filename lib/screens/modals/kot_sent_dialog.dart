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
    // Live-lookup the ticket: the optimistic local copy is adopted by the
    // server's authoritative ticket (real KOT number) moments after the fire;
    // without the watch this dialog keeps showing the terminal-local guess.
    final provider = context.watch<PosProvider>();
    final printError = provider.kotPrintError;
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
              Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: const BoxDecoration(
                        color: AppColors.vegGreenBg,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.check_circle_rounded,
                        color: AppColors.vegGreen,
                        size: 40,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'KOT Sent to Kitchen!',
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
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
                      '${plural(live.totalQuantity, 'item')} dispatched to kitchen station.',
                      style: const TextStyle(color: AppColors.textMuted, fontSize: 13),
                    ),
                    if (printError != null) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Icon(Icons.print_disabled, color: AppColors.nonVegRed, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              printError,
                              style: const TextStyle(color: AppColors.nonVegRed, fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          final messenger = ScaffoldMessenger.of(context);
                          final ok = await provider.reprintKot(live);
                          if (ok) {
                            messenger.showSnackBar(
                              const SnackBar(content: Text('KOT sent to the printer')),
                            );
                          }
                        },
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
