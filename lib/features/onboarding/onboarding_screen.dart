import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../app/widgets/modern_ui.dart';
import '../../domain/models/recording.dart';
import '../../l10n/app_localizations.dart';

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  ModelProfileTier _selected = ModelProfileTier.balanced;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final c = SpeechieColors.of(context);
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: c.canvas,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 580),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
              child: SpeechieSurface(
                elevated: true,
                radius: 20,
                padding: const EdgeInsets.fromLTRB(28, 30, 28, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const SpeechieBrandMark(size: 40),
                        const SizedBox(width: 12),
                        Flexible(
                          child: SpeechiePill(
                            label: l10n.privacyTagline,
                            dotColor: c.success,
                            foregroundColor: c.success,
                            backgroundColor: c.successSoft,
                            borderColor: c.success.withValues(alpha: 0.25),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    Text(
                      l10n.onboardingTitle,
                      style: theme.textTheme.headlineLarge,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      l10n.privacyPromiseLong,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: c.inkSecondary,
                      ),
                    ),
                    const SizedBox(height: 24),
                    SpeechieSectionHeader(title: l10n.onboardingChooseProfile),
                    _ProfileOptionCard(
                      title: l10n.profileLight,
                      description: l10n.profileLightDesc,
                      icon: Icons.bolt_rounded,
                      selected: _selected == ModelProfileTier.light,
                      onTap: () =>
                          setState(() => _selected = ModelProfileTier.light),
                    ),
                    const SizedBox(height: 10),
                    _ProfileOptionCard(
                      title: l10n.profileBalanced,
                      description: l10n.profileBalancedDesc,
                      icon: Icons.tune_rounded,
                      badge: 'Aanbevolen',
                      selected: _selected == ModelProfileTier.balanced,
                      onTap: () =>
                          setState(() => _selected = ModelProfileTier.balanced),
                    ),
                    const SizedBox(height: 10),
                    _ProfileOptionCard(
                      title: l10n.profileQuality,
                      description: l10n.profileQualityDesc,
                      icon: Icons.auto_awesome_rounded,
                      selected: _selected == ModelProfileTier.highQuality,
                      onTap: () => setState(
                        () => _selected = ModelProfileTier.highQuality,
                      ),
                    ),
                    const SizedBox(height: 26),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            onPressed: () {
                              ref
                                  .read(appSettingsProvider.notifier)
                                  .completeOnboarding(_selected);
                            },
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 15),
                            ),
                            child: Text(l10n.onboardingContinue),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Center(
                      child: TextButton(
                        onPressed: () {
                          ref
                              .read(appSettingsProvider.notifier)
                              .completeOnboarding(_selected);
                        },
                        child: Text(l10n.onboardingSkip),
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

class _ProfileOptionCard extends StatelessWidget {
  const _ProfileOptionCard({
    required this.title,
    required this.description,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  final String title;
  final String description;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final c = SpeechieColors.of(context);
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(13),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 130),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: selected ? c.accentSoft.withValues(alpha: 0.7) : c.canvas,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: selected ? c.accent : c.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            SpeechieIconBox(
              icon: icon,
              color: selected ? c.accent : c.inkSecondary,
              backgroundColor: selected ? c.surface : c.surfaceSubtle,
              size: 38,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(title, style: theme.textTheme.titleMedium),
                      if (badge != null) ...[
                        const SizedBox(width: 8),
                        SpeechiePill(
                          label: badge!,
                          foregroundColor: c.accent,
                          backgroundColor: c.accentSoft,
                          borderColor: c.accent.withValues(alpha: 0.3),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(description, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 20,
              color: selected ? c.accent : c.borderStrong,
            ),
          ],
        ),
      ),
    );
  }
}
