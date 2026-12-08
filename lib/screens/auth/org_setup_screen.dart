import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/api/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/pos_provider.dart';
import 'device_recovery_link.dart';
import 'org_registration_screen.dart';
import 'pin_login_screen.dart';

/// First-run terminal setup for SaaS terminals: binds this device to an
/// organization via its join code (from the owner's console),
/// then loads that org's outlets + staff for PIN login.
class OrgSetupScreen extends StatefulWidget {
  /// When true this replaces the currently bound tenant (change-org flow).
  final bool rebind;

  const OrgSetupScreen({super.key, this.rebind = false});

  @override
  State<OrgSetupScreen> createState() => _OrgSetupScreenState();
}

class _OrgSetupScreenState extends State<OrgSetupScreen> {
  final TextEditingController _codeC = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _codeC.dispose();
    super.dispose();
  }

  Future<void> _continue() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final provider = context.read<PosProvider>();
    try {
      if (widget.rebind) {
        await provider.rebindOrg(_codeC.text);
      } else {
        await provider.bootstrapOrg(_codeC.text);
      }
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const PinLoginScreen()),
      );
    } on ApiException catch (e) {
      _fail(
        e.code == 'invalid_org_code'
            ? 'This code is not active. Ask the owner for the current code.'
            : e.message,
      );
    } on NetworkException {
      _fail('Cannot reach the server. Check your connection and try again.');
    } on FormatException catch (e) {
      _fail(e.message);
    } catch (_) {
      _fail('Something went wrong. Try again.');
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.creamBg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Image.asset(
                    'assets/logo.png',
                    width: 220,
                    fit: BoxFit.contain,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Set Up This Device',
                    style: TextStyle(fontWeight: FontWeight.w900, fontSize: 22),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Enter your organization code to set up this device.\n'
                    'Ask your restaurant owner for the code in their owner console.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _codeC,
                    textCapitalization: TextCapitalization.characters,
                    autocorrect: false,
                    enabled: !_busy,
                    maxLength: 20,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(
                        RegExp(r'[A-Za-z0-9-]'),
                      ),
                    ],
                    decoration: InputDecoration(
                      labelText: 'Organization code',
                      hintText: 'e.g. ABCD2345',
                      prefixIcon: const Icon(Icons.business_outlined, size: 20),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      errorText: _error,
                      counterText: '',
                    ),
                    onSubmitted: (_) => _continue(),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primaryGreen,
                      ),
                      onPressed: _busy ? null : _continue,
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text(
                              'Continue',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 16,
                              ),
                            ),
                    ),
                  ),
                  if (!_busy)
                    DeviceRecoveryLink(
                      apiBaseUrl: context.read<PosProvider>().apiBaseUrl,
                    ),
                  const SizedBox(height: 12),
                  Row(
                    children: const [
                      Expanded(child: Divider()),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          'or',
                          style: TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      Expanded(child: Divider()),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.add_business_outlined, size: 20),
                      label: const Text(
                        'Create new organization',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                      onPressed: _busy
                          ? null
                          : () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const OrgRegistrationScreen(),
                                ),
                              );
                            },
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'New here? Start your 7-day free trial — no card needed.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
