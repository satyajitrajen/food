import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/payments/billing_policy.dart';
import '../core/theme/app_theme.dart';
import '../providers/pos_provider.dart';

/// App-level subscription notice, outside the route content so it doesn't
/// cover navigation or action buttons.
class LicenseBanner extends StatelessWidget {
  final Widget child;

  const LicenseBanner({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PosProvider>();
    final canRenewHere = provider.isAdmin && anyBillingAllowed;
    final renew = canRenewHere
        ? 'Renew in Settings → Subscription.'
        : 'Contact your account owner.';
    // The subscription banner should ONLY be shown when:
    // 1. API mode is enabled.
    // 2. An organization is bound and initial terminal setup is complete.
    // 3. A staff member is authenticated/working in the POS.
    // 4. An entitlement has actually been loaded and is inactive/expired/suspended.
    final blocked = provider.apiEnabled &&
        provider.orgCode != null &&
        !provider.needsOrgSetup &&
        provider.currentStaff != null &&
        provider.entitlement != null &&
        !provider.licenseActive;
    if (blocked) {
      final entitle = provider.entitlement!;
      final status = entitle.status;
      final hardStop = const {'suspended', 'closed', 'cancelled'}.contains(status);
      final message = hardStop
          ? 'Service is suspended. Orders, payment and shift close are unavailable. Contact your account owner.'
          : 'New orders, added items and new shifts are paused. You can finish existing orders and close the open shift. $renew';
      return _banner(child, message, warn: true,
          verified: provider.licenseTokenVerified);
    }

    // Grace window after the trial/period ended: still working, but say so
    // loudly — otherwise the shop only finds out when orders stop.
    final graceEnd = provider.graceEndsOn;
    if (graceEnd != null &&
        provider.orgCode != null &&
        !provider.needsOrgSetup &&
        provider.currentStaff != null) {
      final ended = provider.entitlement!.status == 'trial' ? 'Free trial ended' : 'Subscription ended';
      return _banner(
          child,
          '$ended. New orders are still available during the grace period. '
          '$renew',
          warn: true,
          verified: false);
    }

    // Soft nudge during the free trial: only when ≤3 days remain and
    // auto-pay is not armed, so owners are not surprised when it ends.
    final card = provider.subscriptionStatus;
    final trialLeft = provider.trialDaysLeft;
    final showTrialNudge = canRenewHere &&
        provider.apiEnabled &&
        provider.orgCode != null &&
        !provider.needsOrgSetup &&
        provider.currentStaff != null &&
        provider.licenseActive &&
        trialLeft > 0 &&
        trialLeft <= 3 &&
        (card == null || (card.isTrial && !card.autoRenewLive));
    if (showTrialNudge) {
      return _banner(
          child,
          card?.isFree ?? false
              ? 'Free use ends in $trialLeft day${trialLeft == 1 ? '' : 's'}. After that, choose a plan in Settings → Subscription.'
              : 'Free trial ends in $trialLeft day${trialLeft == 1 ? '' : 's'} — '
          '${appleBillingEnabled ? 'subscribe' : 'enable auto-pay'} in Settings → Subscription.',
          warn: false,
          verified: false);
    }
    return child;
  }

  Widget _banner(Widget child, String message,
      {required bool warn, required bool verified}) {
    return Column(
      children: [
        Material(
          color: warn ? AppColors.creamSubtle : AppColors.primaryGreen,
          child: SafeArea(
            bottom: false,
            child: Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    Icon(Icons.info_outline,
                        color: warn ? AppColors.textDark : Colors.white,
                        size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        message,
                        style: TextStyle(
                            color: warn ? AppColors.textDark : Colors.white,
                            fontWeight: FontWeight.w700, fontSize: 13),
                      ),
                    ),
                    if (verified)
                      Tooltip(
                        message: 'License verified',
                        child: Icon(Icons.verified_user_outlined,
                            color: warn ? AppColors.textDark : Colors.white,
                            size: 18),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Expanded(child: Builder(builder: (context) =>
            MediaQuery.removePadding(context: context, removeTop: true, child: child))),
      ],
    );
  }
}
