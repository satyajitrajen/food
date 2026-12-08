import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../models/staff_model.dart';
import '../../providers/pos_provider.dart';
import '../transactions/transactions_screen.dart';
import '../kitchen/kitchen_board_screen.dart';
import '../shift/shift_dashboard_screen.dart';
import '../cash_drawer/cash_drawer_screen.dart';
import '../expenses/expense_screen.dart';
import '../customers/customer_screen.dart';
import '../inventory/inventory_screen.dart';
import '../reports/reports_screen.dart';
import '../settings/settings_screen.dart';
import '../settings/menu_admin_screen.dart';
import '../settings/staff_admin_screen.dart';
import '../auth/pin_login_screen.dart';
import '../auth/select_outlet_screen.dart';
import '../printer/printer_status_screen.dart';
import 'attendance_screen.dart';
import 'customer_menu_qr_screen.dart';
import '../../widgets/staff_avatar.dart';
import 'my_profile_screen.dart';
import '../settings/dining_sections_screen.dart';
import '../reports/daily_close_screen.dart';
import '../counter/counter_rush_screen.dart';
import '../drafts/offline_order_draft_screen.dart';

/// Secondary operations hub. Tiles are filtered by role — Admin sees the
/// overall revenue area (Reports) that Manager/Cashier cannot, and back-office
/// tiles (menu/staff/settings) are management-only. Waiters also get three
/// safe tiles (Transactions, Customer Directory, Customer Menu QR); their
/// money actions (refunds, credit ledger) stay ops-only. Outlet-bound staff
/// (waiters/kitchen assigned to one outlet) get no outlet switch tile;
/// org-wide floaters keep the outlet switch tile.
class MoreHubScreen extends StatelessWidget {
  const MoreHubScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PosProvider>();
    final role = provider.currentStaff?.role;
    final isOps = role == StaffRole.admin || role == StaffRole.manager || role == StaffRole.cashier;
    final isAdmin = role == StaffRole.admin;
    final canManage = role == StaffRole.admin || role == StaffRole.manager;
    final isWaiter = role == StaffRole.waiter;

    final tiles = <Widget>[
      if (isOps)
        _tile(
          context: context,
          title: 'Shift Dashboard & Cash',
          subtitle: 'Live float balance, Cash In/Out & Shift Closing',
          icon: Icons.alarm_on,
          color: AppColors.primaryGreen,
          bgColor: AppColors.primaryGreenLight,
          screen: const ShiftDashboardScreen(),
        ),
      if (isOps)
        _tile(
          context: context,
          title: 'Kitchen Display (KDS)',
          subtitle: 'Live KOT order queues and ticket statuses',
          icon: Icons.soup_kitchen,
          color: AppColors.infoBlue,
          bgColor: AppColors.infoBlueBg,
          screen: const KitchenBoardScreen(),
        ),
      if (isOps || isWaiter)
        _tile(
          context: context,
          title: 'Past Transactions & Invoices',
          subtitle: 'View tax receipts, filter payments & issue refunds',
          icon: Icons.receipt_long,
          color: AppColors.vegGreen,
          bgColor: AppColors.vegGreenBg,
          screen: const TransactionsScreen(),
        ),
      if (isOps)
        _tile(
          context: context,
          title: 'Expense Management',
          subtitle: 'Log vendor payments, rent, utility bills & petty cash',
          icon: Icons.money_off,
          color: AppColors.nonVegRed,
          bgColor: AppColors.nonVegRedBg,
          screen: const ExpenseScreen(),
        ),
      if (isOps)
        _tile(
          context: context,
          title: 'Cash Drawer Math Ledger',
          subtitle: 'Live cash drawer tracking: Opening + Sales - Expenses',
          icon: Icons.point_of_sale,
          color: AppColors.saffronAmber,
          bgColor: AppColors.saffronAmberBg,
          screen: const CashDrawerScreen(),
        ),
      if (isOps || isWaiter)
        _tile(
          context: context,
          title: 'Customer Directory',
          subtitle: 'Customer contact book, visits, spend & credit ledger',
          icon: Icons.people_outline,
          color: AppColors.primaryGreen,
          bgColor: AppColors.primaryGreenLight,
          screen: const CustomerScreen(),
        ),
      if (isOps)
        _tile(
          context: context,
          title: 'Inventory & Suppliers',
          subtitle: 'Stock balances, low stock alerts & purchase history',
          icon: Icons.inventory_2_outlined,
          color: AppColors.infoBlue,
          bgColor: AppColors.infoBlueBg,
          screen: const InventoryScreen(),
        ),
      if (canManage)
        _tile(
          context: context,
          title: 'Staff Attendance',
          subtitle: 'Who clocked in today, hours worked & full log',
          icon: Icons.fact_check_outlined,
          color: AppColors.primaryGreen,
          bgColor: AppColors.primaryGreenLight,
          screen: const AttendanceScreen(),
        ),
      if (isOps || isWaiter)
        _tile(
          context: context,
          title: 'Customer Menu QR',
          subtitle: 'Print a scan-QR so guests can browse the live menu',
          icon: Icons.qr_code_2,
          color: AppColors.primaryGreen,
          bgColor: AppColors.primaryGreenLight,
          screen: const CustomerMenuQrScreen(),
        ),
      if (isOps || isWaiter)
        _tile(
          context: context,
          title: 'Counter rush',
          subtitle: 'Quick takeaway, pickup tokens, ticket age & guest Ready display',
          icon: Icons.bolt_outlined,
          color: AppColors.saffronAmber,
          bgColor: AppColors.saffronAmberBg,
          screen: const CounterRushScreen(),
        ),
      if (isOps || isWaiter)
        _tile(
          context: context,
          title: 'Offline order draft',
          subtitle: 'Save a takeaway draft when the connection drops',
          icon: Icons.cloud_off_outlined,
          color: AppColors.infoBlue,
          bgColor: AppColors.infoBlueBg,
          screen: const OfflineOrderDraftScreen(),
        ),
      if (isOps)
        _tile(
          context: context,
          title: 'Printer Status & Test',
          subtitle: 'Connected printer name, connection test & sample print',
          icon: Icons.print_outlined,
          color: AppColors.textDark,
          bgColor: AppColors.creamSubtle,
          screen: const PrinterStatusScreen(),
        ),
      // Overall revenue analytics — Admin only.
      if (isAdmin)
        _tile(
          context: context,
          title: 'Owner daily close',
          subtitle: 'Gross/net sales, refunds by method, cash variance & open bills export',
          icon: Icons.summarize_outlined,
          color: AppColors.vegGreen,
          bgColor: AppColors.vegGreenBg,
          screen: const DailyCloseScreen(),
        ),
      if (isAdmin)
        _tile(
          context: context,
          title: 'Reports & Analytics',
          subtitle: 'Daily gross/net sales, category breakdown & profit snapshot',
          icon: Icons.analytics_outlined,
          color: AppColors.vegGreen,
          bgColor: AppColors.vegGreenBg,
          screen: const ReportsScreen(),
        ),
      // Back-office management (Admin/Manager; server enforces too).
      if (canManage)
        _tile(
          context: context,
          title: 'Menu Management',
          subtitle: 'Add/edit items, categories, prices & availability',
          icon: Icons.restaurant_menu,
          color: AppColors.primaryGreen,
          bgColor: AppColors.primaryGreenLight,
          screen: const MenuAdminScreen(),
        ),
      if (canManage)
        _tile(
          context: context,
          title: 'Sections & tables',
          subtitle: 'Dining sections, tables and seats',
          icon: Icons.layers_outlined,
          color: AppColors.primaryGreen,
          bgColor: AppColors.primaryGreenLight,
          screen: const DiningSectionsScreen(),
        ),
      if (canManage)
        _tile(
          context: context,
          title: 'Staff Management',
          subtitle: 'Add staff, roles, PIN resets & account status',
          icon: Icons.badge_outlined,
          color: AppColors.infoBlue,
          bgColor: AppColors.infoBlueBg,
          screen: const StaffAdminScreen(),
        ),
      if (canManage)
        _tile(
          context: context,
          title: 'POS Configuration & Settings',
          subtitle: 'Restaurant profile, tax, UPI & printers',
          icon: Icons.settings_outlined,
          color: AppColors.textDark,
          bgColor: AppColors.creamSubtle,
          screen: const SettingsScreen(),
        ),
      // Single-outlet staff (waiters/kitchen assigned to one outlet) are
      // locked to it: no switching tile. Org-wide floaters keep it.
      if (provider.currentStaff?.outletId == null)
        _tile(
          context: context,
          title: 'Switch outlet',
          subtitle: 'Currently connected to ${provider.currentOutlet.name}',
          icon: Icons.store_mall_directory_outlined,
          color: AppColors.textDark,
          bgColor: AppColors.creamSubtle,
          screen: const SelectOutletScreen(),
        ),
    ];

    return Scaffold(
      backgroundColor: AppColors.creamBg,
      appBar: AppBar(
        title: const Text('Restaurant Operations', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
        backgroundColor: Colors.white,
        elevation: 0,
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Staff profile banner: tap for My profile (details, PIN, photo).
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const MyProfileScreen())),
              child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: Row(
                children: [
                  StaffAvatar(
                    name: provider.currentStaff?.name ?? '',
                    avatarUrl: provider.currentStaff?.avatarUrl ?? '',
                    apiBase: provider.apiBaseUrl,
                    radius: 26,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          provider.currentStaff?.name ?? 'Staff',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                        ),
                        Text(
                            '${provider.currentStaff?.roleTitle ?? ""} · ${provider.currentOutlet.name} · ${provider.currentOutlet.terminal}',
                          style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
                        ),
                        const SizedBox(height: 4),
                        const Text('My profile, PIN & photo',
                            style: TextStyle(color: AppColors.primaryGreen, fontSize: 12, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.logout, color: AppColors.nonVegRed),
                    tooltip: 'Lock Register / Switch Staff',
                    onPressed: () {
                      provider.logout();
                      Navigator.of(context).pushAndRemoveUntil(
                        MaterialPageRoute(builder: (_) => const PinLoginScreen()),
                        (route) => false,
                      );
                    },
                  ),
                ],
              ),
            ),
            ),
            const SizedBox(height: 20),
            ...tiles,
          ],
        ),
      ),
    );
  }

  Widget _tile({
    required BuildContext context,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required Color bgColor,
    required Widget screen,
  }) {
    return Column(
      children: [
        InkWell(
          onTap: () {
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
          },
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.borderLight),
              boxShadow: [
                BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 8, offset: const Offset(0, 3)),
              ],
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: bgColor,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: color, size: 24),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                      const SizedBox(height: 2),
                      Text(subtitle, style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
                    ],
                  ),
                ),
                const Icon(Icons.arrow_forward_ios, size: 14, color: AppColors.textLight),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
      ],
    );
  }
}
