import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../app/widgets/modern_ui.dart';
import '../../core/security/app_lock_service.dart';

/// Modern lock screen that protects Speechie with a local PIN and optional
/// device biometrics.
class LockScreen extends StatefulWidget {
  const LockScreen({
    super.key,
    required this.lockService,
    required this.biometricsEnabled,
    required this.onUnlocked,
    this.title = 'Speechie is vergrendeld',
    this.subtitle =
        'Je opnames, transcripties en samenvattingen blijven veilig en 100% lokaal op dit apparaat.',
    this.privacyBadgeText = '100% lokaal & versleuteld',
    this.pinLabel = 'Pincode',
    this.pinHint = 'Voer je pincode in',
    this.unlockButtonLabel = 'Ontgrendelen',
    this.biometricButtonLabel = 'Ontgrendel met biometrie',
    this.biometricReason = 'Ontgrendel Speechie',
    this.wrongPinError = 'Onjuiste pincode. Probeer het opnieuw.',
    this.emptyPinError = 'Voer eerst je pincode in.',
    this.biometricFailedError =
        'Biometrische ontgrendeling mislukt. Gebruik je pincode.',
  });

  final AppLockService lockService;
  final bool biometricsEnabled;
  final VoidCallback onUnlocked;

  final String title;
  final String subtitle;
  final String privacyBadgeText;
  final String pinLabel;
  final String pinHint;
  final String unlockButtonLabel;
  final String biometricButtonLabel;
  final String biometricReason;
  final String wrongPinError;
  final String emptyPinError;
  final String biometricFailedError;

  static const Key pinFieldKey = Key('lock_screen_pin_field');
  static const Key unlockButtonKey = Key('lock_screen_unlock_button');
  static const Key biometricButtonKey = Key('lock_screen_biometric_button');
  static const Key errorTextKey = Key('lock_screen_error_text');

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  final TextEditingController _pinController = TextEditingController();
  final FocusNode _pinFocusNode = FocusNode();

  bool _biometricsAvailable = false;
  bool _isVerifying = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _checkBiometrics();
  }

  @override
  void didUpdateWidget(covariant LockScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.biometricsEnabled != widget.biometricsEnabled ||
        oldWidget.lockService != widget.lockService) {
      _checkBiometrics();
    }
  }

  @override
  void dispose() {
    _pinController.dispose();
    _pinFocusNode.dispose();
    super.dispose();
  }

  Future<void> _checkBiometrics() async {
    if (!widget.biometricsEnabled) {
      if (mounted && _biometricsAvailable) {
        setState(() => _biometricsAvailable = false);
      }
      return;
    }

    final available = await widget.lockService.canUseBiometrics();
    if (mounted) {
      setState(() => _biometricsAvailable = available);
    }
  }

  Future<void> _submitPin() async {
    if (_isVerifying) {
      return;
    }

    final pin = _pinController.text.trim();
    if (pin.isEmpty) {
      setState(() => _errorMessage = widget.emptyPinError);
      return;
    }

    setState(() {
      _isVerifying = true;
      _errorMessage = null;
    });

    final ok = await widget.lockService.verifyPin(pin);
    if (!mounted) {
      return;
    }

    if (ok) {
      setState(() => _isVerifying = false);
      widget.onUnlocked();
      return;
    }

    _pinController.clear();
    setState(() {
      _isVerifying = false;
      _errorMessage = widget.wrongPinError;
    });
    _pinFocusNode.requestFocus();
  }

  Future<void> _unlockWithBiometrics() async {
    if (_isVerifying) {
      return;
    }

    setState(() {
      _isVerifying = true;
      _errorMessage = null;
    });

    final ok = await widget.lockService.authenticateWithBiometrics(
      localizedReason: widget.biometricReason,
    );
    if (!mounted) {
      return;
    }

    if (ok) {
      setState(() => _isVerifying = false);
      widget.onUnlocked();
      return;
    }

    setState(() {
      _isVerifying = false;
      _errorMessage = widget.biometricFailedError;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = SpeechieColors.of(context);
    final theme = Theme.of(context);
    final showBiometrics = widget.biometricsEnabled && _biometricsAvailable;

    return Scaffold(
      backgroundColor: c.canvas,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
              child: SpeechieSurface(
                elevated: true,
                radius: 20,
                padding: const EdgeInsets.fromLTRB(26, 30, 26, 26),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: SpeechieBrandMark(size: 52)),
                    const SizedBox(height: 16),
                    Center(
                      child: SpeechiePill(
                        label: widget.privacyBadgeText,
                        icon: Icons.shield_outlined,
                        foregroundColor: c.success,
                        backgroundColor: c.successSoft,
                        borderColor: c.success.withValues(alpha: 0.25),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      widget.title,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      widget.subtitle,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: c.inkSecondary,
                      ),
                    ),
                    const SizedBox(height: 24),
                    TextField(
                      key: LockScreen.pinFieldKey,
                      controller: _pinController,
                      focusNode: _pinFocusNode,
                      obscureText: true,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      autocorrect: false,
                      enableSuggestions: false,
                      enabled: !_isVerifying,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(
                          AppLockService.maxPinLength,
                        ),
                      ],
                      onChanged: (_) {
                        if (_errorMessage != null) {
                          setState(() => _errorMessage = null);
                        }
                      },
                      onSubmitted: (_) => _submitPin(),
                      decoration: InputDecoration(
                        labelText: widget.pinLabel,
                        hintText: widget.pinHint,
                        prefixIcon: const Icon(Icons.lock_outline_rounded, size: 19),
                      ),
                    ),
                    if (_errorMessage != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: c.dangerSoft,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: c.danger.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.error_outline_rounded,
                              size: 18,
                              color: c.danger,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _errorMessage!,
                                key: LockScreen.errorTextKey,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: c.danger,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      key: LockScreen.unlockButtonKey,
                      onPressed: _isVerifying ? null : _submitPin,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: _isVerifying
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: theme.colorScheme.onPrimary,
                              ),
                            )
                          : Text(widget.unlockButtonLabel),
                    ),
                    if (showBiometrics) ...[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        key: LockScreen.biometricButtonKey,
                        onPressed:
                            _isVerifying ? null : _unlockWithBiometrics,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 13),
                        ),
                        icon: const Icon(Icons.fingerprint_rounded, size: 19),
                        label: Text(widget.biometricButtonLabel),
                      ),
                    ],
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
