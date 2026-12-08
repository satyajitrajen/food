import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens the owner-only recovery sign-in. This destination has no billing UI
/// and requires the owner account credentials, not the POS PIN.
class DeviceRecoveryLink extends StatelessWidget {
  const DeviceRecoveryLink({super.key, required this.apiBaseUrl});

  final String apiBaseUrl;

  @override
  Widget build(BuildContext context) {
    final url = Uri.tryParse(apiBaseUrl)?.resolve('/console/device-setup');
    if (url == null || !url.hasAuthority) return const SizedBox.shrink();
    return TextButton(
      onPressed: () async {
        var launched = false;
        try {
          launched = await launchUrl(url, mode: LaunchMode.externalApplication);
        } catch (_) {
          // Give the existing browser path if this device cannot open a URL.
        }
        if (!launched && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Open $url in a browser and sign in as the owner.'),
            ),
          );
        }
      },
      child: const Text('Owner: recover device code or POS PIN'),
    );
  }
}
