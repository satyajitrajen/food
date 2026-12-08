import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/payments/billing_policy.dart';
import '../../core/theme/app_theme.dart';
import '../../models/app_nav.dart';
import '../../providers/pos_provider.dart';
import '../printer/printer_status_screen.dart';
import '../settings/menu_admin_screen.dart';
import '../settings/printer_settings_dialog.dart';
import '../settings/settings_screen.dart';

class FirstShiftGuide extends StatelessWidget {
  const FirstShiftGuide({super.key, required this.provider});

  final PosProvider provider;

  @override
  Widget build(BuildContext context) {
    final menuReady = provider.menuItems.any((item) => item.isAvailable);
    final hasMenu = provider.menuItems.isNotEmpty;
    final printerReady = provider.billingPrinterConfig.isConfigured;
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 16),
      child: ExpansionTile(
        initiallyExpanded: !menuReady,
        leading: const Icon(Icons.checklist, color: AppColors.primaryGreen),
        title: const Text('First-shift setup'),
        subtitle: Text(
          menuReady
              ? 'Set up printing or practice a bill'
              : 'Set up your menu before taking orders',
        ),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        children: [
          ListTile(
            leading: Icon(
              menuReady ? Icons.check_circle_outline : Icons.restaurant_menu,
            ),
            title: Text(
              menuReady
                  ? 'Menu ready'
                  : hasMenu
                  ? 'Make a dish available'
                  : 'Add your first dish',
            ),
            subtitle: const Text(
              'Enter a dish, category and price, or manage existing items.',
            ),
            onTap: hasMenu
                ? () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const MenuAdminScreen(),
                    ),
                  )
                : () => MenuAdminScreen.showAddItem(context),
            trailing: const Icon(Icons.chevron_right),
          ),
          if (provider.apiEnabled)
            ListTile(
              leading: const Icon(Icons.upload_file_outlined),
              title: const Text('Preview and import a menu CSV'),
              subtitle: const Text(
                'Under Import dishes in the owner console, choose a CSV and preview it for your outlet.',
              ),
              onTap: appleBillingEnabled
                  ? null
                  : () async {
                      final url = Uri.tryParse(
                        provider.apiBaseUrl,
                      )?.resolve('/console');
                      if (url == null || !url.hasAuthority) return;
                      var opened = false;
                      try {
                        opened = await launchUrl(
                          url,
                          mode: LaunchMode.externalApplication,
                        );
                      } catch (_) {
                        // Some terminals require the owner to open the console separately.
                      }
                      if (!opened && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Open $url and select Import dishes.',
                            ),
                          ),
                        );
                      }
                    },
              trailing: appleBillingEnabled
                  ? null
                  : const Icon(Icons.open_in_new),
            ),
          ListTile(
            leading: const Icon(Icons.calculate_outlined),
            title: const Text('Review taxes and payments'),
            subtitle: const Text(
              'Confirm GST and charges. Add your UPI QR if you take UPI payments.',
            ),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
            trailing: const Icon(Icons.chevron_right),
          ),
          ListTile(
            leading: const Icon(Icons.print_outlined),
            title: Text(
              printerReady ? 'Test your printer' : 'Set up your printer',
            ),
            subtitle: const Text(
              'Print a test page without creating a sale, or skip if you do not use a printer.',
            ),
            onTap: printerReady
                ? () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PrinterStatusScreen(),
                    ),
                  )
                : () => showPrinterSettingsDialog(context, provider),
            trailing: const Icon(Icons.chevron_right),
          ),
          ListTile(
            leading: const Icon(Icons.receipt_long_outlined),
            title: const Text('Practice a bill'),
            subtitle: const Text(
              'Try a sample order without creating a live ticket or sale.',
            ),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const PracticeBillScreen(),
              ),
            ),
            trailing: const Icon(Icons.chevron_right),
          ),
          ListTile(
            leading: const Icon(Icons.point_of_sale_outlined),
            title: Text(
              provider.currentShift == null
                  ? 'Open a live shift'
                  : 'Live shift is open',
            ),
            subtitle: const Text(
              'When you are ready for real orders, check the shift and opening cash.',
            ),
            onTap: () => provider.goToDest(AppDest.shiftCash),
            trailing: const Icon(Icons.chevron_right),
          ),
        ],
      ),
    );
  }
}

/// A disposable walkthrough with no POS provider, printer, or API writes.
class PracticeBillScreen extends StatefulWidget {
  const PracticeBillScreen({super.key});

  @override
  State<PracticeBillScreen> createState() => _PracticeBillScreenState();
}

class _PracticeBillScreenState extends State<PracticeBillScreen> {
  int _step = 0;

  static const _steps = [
    (
      'Add an item',
      'A customer orders a Masala Chai to take away. Add it to the sample bill.',
      'Add Masala Chai · ₹50',
    ),
    (
      'Send the kitchen ticket',
      'The order has one Masala Chai. A kitchen order ticket (KOT) tells the kitchen what to prepare.',
      'Simulate sending the KOT',
    ),
    (
      'Take payment',
      'The total is ₹50. The customer hands you ₹50 in cash.',
      'Simulate taking ₹50 cash',
    ),
    (
      'Practice bill complete',
      'In a live shift this would finish the bill. This practice did not send a kitchen ticket, take payment, or add anything to reports.',
      'Done',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final (title, detail, action) = _steps[_step];
    final done = _step == _steps.length - 1;
    return Scaffold(
      appBar: AppBar(title: const Text('Practice bill')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text('Practice only · Nothing is saved or printed'),
          const SizedBox(height: 24),
          Text('Step ${_step + 1} of ${_steps.length}'),
          Text(title, style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text(detail),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: done
                ? () => Navigator.of(context).pop()
                : () => setState(() => _step++),
            child: Text(action),
          ),
          if (done)
            TextButton(
              onPressed: () => setState(() => _step = 0),
              child: const Text('Practice again'),
            ),
        ],
      ),
    );
  }
}
