import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/format.dart';
import '../../core/theme/app_theme.dart';
import '../../models/counter_ticket_model.dart';
import '../../models/menu_model.dart';
import '../../models/order_model.dart';
import '../../providers/pos_provider.dart';
import '../cart/cart_view.dart';
import '../modals/variant_and_modifiers_dialog.dart';

/// Takeaway rush queue: quick common items, pickup tokens, ticket age, and a
/// guest-facing Ready display link.
class CounterRushScreen extends StatefulWidget {
  const CounterRushScreen({super.key});

  @override
  State<CounterRushScreen> createState() => _CounterRushScreenState();
}

class _CounterRushScreenState extends State<CounterRushScreen> {
  List<CounterTicket> _tickets = const [];
  DateTime _serverTime = DateTime.now().toUtc();
  String? _error;
  bool _loading = true;
  bool _busy = false;
  Timer? _clock;
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final provider = context.read<PosProvider>();
      if (provider.newOrderType != OrderType.takeaway) {
        provider.setNewOrderType(OrderType.takeaway);
      }
      _load();
    });
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _refresh = Timer.periodic(const Duration(seconds: 8), (_) {
      if (mounted && !_busy) _load(silent: true);
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final result = await context.read<PosProvider>().fetchCounterTickets();
      if (!mounted) return;
      setState(() {
        _tickets = result.tickets;
        _serverTime = result.serverTime;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _setStatus(CounterTicket ticket, String status) async {
    setState(() => _busy = true);
    try {
      await context
          .read<PosProvider>()
          .setCounterTicketStatus(ticket.orderId, status);
      await _load(silent: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openReadyDisplay() async {
    setState(() => _busy = true);
    try {
      final url = await context.read<PosProvider>().createCounterDisplayUrl();
      if (!mounted) return;
      await Clipboard.setData(ClipboardData(text: url));
      final uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Ready display link copied. Open it on the guest screen.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _quickAdd(MenuItem item) {
    final provider = context.read<PosProvider>();
    if (!provider.canTakeOrders || !item.isAvailable) return;
    if (item.hasVariants || item.hasModifiers) {
      VariantAndModifiersDialog.show(
        context,
        item: item,
        onConfirm: (variant, modifiers, note, qty) {
          provider.addToCart(item,
              variant: variant, modifiers: modifiers, note: note, quantity: qty);
        },
      );
      return;
    }
    provider.addToCart(item);
  }

  String _ageLabel(CounterTicket ticket) {
    // Advance from the last server snapshot so age keeps ticking between polls.
    final now = _serverTime.add(DateTime.now().toUtc().difference(_serverTime));
    final live = ticket.ageAt(now);
    final minutes = live.inMinutes;
    if (minutes < 1) return '${live.inSeconds}s';
    if (minutes < 60) return '${minutes}m';
    return '${live.inHours}h ${minutes % 60}m';
  }

  Color _ageColor(CounterTicket ticket) {
    final minutes = ticket.ageAt(DateTime.now().toUtc()).inMinutes;
    if (minutes >= 15) return AppColors.danger;
    if (minutes >= 8) return AppColors.warning;
    return AppColors.textMuted;
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PosProvider>();
    final favorites = provider.menuItems
        .where((m) => m.isAvailable && (m.isBestseller || !m.hasVariants))
        .take(12)
        .toList();
    final wide = MediaQuery.sizeOf(context).width >= 980;

    return Scaffold(
      backgroundColor: AppColors.creamBg,
      appBar: AppBar(
        title: const Text('Counter rush',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
        backgroundColor: Colors.white,
        elevation: 0,
        actions: [
          TextButton(
            onPressed: _busy ? null : _openReadyDisplay,
            child: const Text('Guest Ready display'),
          ),
          IconButton(
            onPressed: _busy ? null : () => _load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: wide
          ? Row(
              children: [
                Expanded(child: _queue(provider, favorites)),
                const VerticalDivider(width: 1, color: AppColors.borderLight),
                const SizedBox(width: 400, child: CartViewScreen(embedded: true)),
              ],
            )
          : _queue(provider, favorites),
    );
  }

  Widget _queue(PosProvider provider, List<MenuItem> favorites) {
    return RefreshIndicator(
      onRefresh: () => _load(),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Common takeaway items',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 8),
          if (favorites.isEmpty)
            const Text('No available menu items yet.',
                style: TextStyle(color: AppColors.textMuted))
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in favorites)
                  ActionChip(
                    label: Text('${item.name} · ${formatInr(item.price)}'),
                    onPressed: provider.canTakeOrders
                        ? () => _quickAdd(item)
                        : null,
                  ),
              ],
            ),
          const SizedBox(height: 20),
          Row(
            children: [
              const Expanded(
                child: Text('Pickup queue',
                    style:
                        TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              ),
              Text(plural(_tickets.length, 'open token'),
                  style: const TextStyle(
                      color: AppColors.textMuted, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 8),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            Text(_error!, style: const TextStyle(color: AppColors.danger))
          else if (_tickets.isEmpty)
            const Text('No open takeaway pickups in the last 24 hours.',
                style: TextStyle(color: AppColors.textMuted))
          else
            for (final ticket in _tickets)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(ticket.token,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w900, fontSize: 20)),
                          const SizedBox(height: 2),
                          Text(ticket.statusLabel,
                              style: const TextStyle(
                                  color: AppColors.textMuted, fontSize: 13)),
                        ],
                      ),
                    ),
                    Text(_ageLabel(ticket),
                        style: TextStyle(
                          color: _ageColor(ticket),
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        )),
                    const SizedBox(width: 10),
                    if (ticket.status == 'needs_ready')
                      FilledButton(
                        onPressed:
                            _busy ? null : () => _setStatus(ticket, 'ready'),
                        child: const Text('Ready'),
                      )
                    else if (ticket.status == 'ready')
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () => _setStatus(ticket, 'collected'),
                        child: const Text('Collected'),
                      )
                    else
                      Text(
                        ticket.statusLabel,
                        style: const TextStyle(
                            color: AppColors.textMuted, fontSize: 12),
                      ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}
