import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/sync/order_intent.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/pos_provider.dart';
import '../../core/format.dart';
import '../../models/order_model.dart';
import 'manager_pin_dialog.dart';

class RefundDialog extends StatefulWidget {
  final RestaurantOrder order;

  const RefundDialog({super.key, required this.order});

  static void show(BuildContext context, RestaurantOrder order) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => RefundDialog(order: order),
    );
  }

  @override
  State<RefundDialog> createState() => _RefundDialogState();
}

class _RefundDialogState extends State<RefundDialog> {
  bool _isFullRefund = true;
  bool _saving = false;
  String? _outcomeMessage;
  String? _amountError;
  late TextEditingController _amountController;
  String _selectedReason = 'Customer Dissatisfaction';

  /// Bill minus what was already refunded (partial refunds add up).
  double get _refundable {
    final order =
        context.read<PosProvider>().orderById(widget.order.id) ?? widget.order;
    return roundMoney(
      (order.grandTotal - order.refundedAmount).clamp(0.0, double.infinity),
    );
  }

  String _refundMode = 'Cash';

  final List<String> _reasons = [
    'Customer Dissatisfaction',
    'Wrong Billing / Overcharged',
    'Food Quality Issue',
    'Order Cancelled After Payment',
    'Other',
  ];

  @override
  void initState() {
    super.initState();
    _amountController = TextEditingController(text: rupeeInput(_refundable));
    // Default to returning money the way it came in.
    _refundMode = 'Original Method';
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _act(PosProvider provider, bool checkStatus) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() {
      _saving = true;
      _outcomeMessage = null;
      _amountError = null;
    });
    if (checkStatus) {
      final result = await provider.recoverRefund(widget.order.id);
      if (!mounted) return;
      setState(() {
        _saving = false;
        if (result.status != OrderIntentStatus.applied) {
          _outcomeMessage = result.message;
        }
        if (result.status == OrderIntentStatus.notApplied && _isFullRefund) {
          _amountController.text = rupeeInput(_refundable);
        }
      });
      if (result.status != OrderIntentStatus.applied) return;
      navigator.pop();
      messenger.showSnackBar(
        const SnackBar(content: Text('The original refund was recorded.')),
      );
      return;
    }

    final value = _amountController.text.trim();
    final parsed = RegExp(r'^[0-9]{1,14}(\.[0-9]{0,2})?$').hasMatch(value)
        ? double.tryParse(value)
        : null;
    final amount = _isFullRefund ? _refundable : (parsed ?? 0.0);
    if (amount <= 0 || amount > _refundable + 0.005) {
      setState(() {
        _saving = false;
        _amountError =
            'Enter an amount up to ${formatInr(_refundable)} with up to 2 decimal places.';
      });
      return;
    }
    final managerPin = await ManagerPinDialog.show(
      context,
      title: 'Refund Authorization',
      description: 'Manager approval required to issue a customer refund.',
    );
    if (!mounted) return;
    if (managerPin == null) {
      setState(() => _saving = false);
      return;
    }
    final isCredit = widget.order.paymentMethod?.toLowerCase() == 'credit';
    final error = await provider.processRefund(
      orderId: widget.order.id,
      amount: amount,
      reason: _selectedReason,
      isFullRefund: _isFullRefund,
      refundMode: isCredit ? 'Original Method' : _refundMode,
      managerPin: managerPin,
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      _outcomeMessage = error;
    });
    if (error != null) return;
    navigator.pop();
    messenger.showSnackBar(
      SnackBar(
        content: Text('Refund of ${formatInr(amount)} recorded'),
        backgroundColor: AppColors.vegGreen,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PosProvider>();
    final pending = provider.hasPendingRefund(widget.order.id);
    final isCredit = widget.order.paymentMethod?.toLowerCase() == 'credit';

    return PopScope(
      canPop: !_saving,
      child: Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: SizedBox(
            width: 540,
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
                        Text(
                          'Refund Invoice ${widget.order.invoiceNumber ?? widget.order.orderNumber}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 17,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close',
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: _saving
                              ? null
                              : () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (!pending) ...[
                      // Full vs Partial Refund Toggle
                      Row(
                        children: [
                          Expanded(
                            child: ChoiceChip(
                              label: const Center(child: Text('Full Refund')),
                              selected: _isFullRefund,
                              selectedColor: AppColors.primaryGreen,
                              labelStyle: TextStyle(
                                color: _isFullRefund
                                    ? Colors.white
                                    : AppColors.textDark,
                                fontWeight: FontWeight.w700,
                              ),
                              onSelected: _saving
                                  ? null
                                  : (_) {
                                      setState(() {
                                        _isFullRefund = true;
                                        _amountController.text = rupeeInput(
                                          _refundable,
                                        );
                                        _amountError = null;
                                      });
                                    },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ChoiceChip(
                              label: const Center(
                                child: Text('Partial Refund'),
                              ),
                              selected: !_isFullRefund,
                              selectedColor: AppColors.primaryGreen,
                              labelStyle: TextStyle(
                                color: !_isFullRefund
                                    ? Colors.white
                                    : AppColors.textDark,
                                fontWeight: FontWeight.w700,
                              ),
                              onSelected: _saving
                                  ? null
                                  : (_) => setState(() {
                                      _isFullRefund = false;
                                      _amountError = null;
                                    }),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _amountController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        // The iPhone number pad has no Done key: tapping anywhere
                        // else closes it so the confirm button is reachable.
                        onTapOutside: (_) =>
                            FocusManager.instance.primaryFocus?.unfocus(),
                        enabled: !_isFullRefund && !_saving,
                        onChanged: (_) => setState(() => _amountError = null),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                        decoration: InputDecoration(
                          labelText: 'Refund Amount (₹)',
                          prefixIcon: const Icon(Icons.currency_rupee),
                          errorText: _amountError,
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'Reason for Refund:',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _reasons.map((r) {
                          final isSelected = _selectedReason == r;
                          return ChoiceChip(
                            label: Text(r),
                            selected: isSelected,
                            selectedColor: AppColors.primaryGreen,
                            labelStyle: TextStyle(
                              color: isSelected
                                  ? Colors.white
                                  : AppColors.textDark,
                              fontWeight: FontWeight.w600,
                              fontSize: 12,
                            ),
                            onSelected: _saving
                                ? null
                                : (_) => setState(() => _selectedReason = r),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'Refund Mode:',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        children:
                            (isCredit
                                    ? ['Original Method']
                                    : ['Cash', 'UPI', 'Original Method'])
                                .map((m) {
                                  final isSelected = _refundMode == m;
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: ChoiceChip(
                                      label: Text(m),
                                      selected: isSelected,
                                      selectedColor: AppColors.primaryGreen,
                                      labelStyle: TextStyle(
                                        color: isSelected
                                            ? Colors.white
                                            : AppColors.textDark,
                                        fontWeight: FontWeight.w600,
                                      ),
                                      onSelected: _saving
                                          ? null
                                          : (_) =>
                                                setState(() => _refundMode = m),
                                    ),
                                  );
                                })
                                .toList(),
                      ),
                      if (isCredit)
                        const Text(
                          'Returns the amount to the customer’s credit account.',
                        )
                      else if (_refundMode == 'Original Method' &&
                          (widget.order.paymentSplits.length > 1 ||
                              widget.order.paymentMethod?.toLowerCase() ==
                                  'split'))
                        const Text(
                          'Divides the refund across the remaining original payment methods.',
                        ),
                    ],
                    if ((pending && !_saving) || _outcomeMessage != null)
                      Text(
                        _outcomeMessage ??
                            'The original refund was not confirmed. Check its status before refunding again.',
                        style: const TextStyle(color: AppColors.nonVegRed),
                      ),
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.nonVegRed,
                        ),
                        onPressed: _saving || (!pending && _refundable <= 0)
                            ? null
                            : () => _act(provider, pending),
                        child: Text(
                          _saving
                              ? 'Waiting for server…'
                              : pending
                              ? 'Check refund status'
                              : 'Confirm Refund',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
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
