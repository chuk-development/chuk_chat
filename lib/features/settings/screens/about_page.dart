// Merge note: Agents's copy of this page was an adaptation that removed what
// its own pubspec lacked — package_info_plus, flutter_svg + assets/logo.svg,
// and the update-check badge — and swapped the chrome for ExpressiveScreen.
// The merged app has all three packages back, so that adaptation is dropped
// whole and upstream's page stands. Kept from Agents: the minimum tap target
// on the version line.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/features/settings/widgets/settings_list_view.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/settings/services/developer_options_service.dart';
import 'package:chuk_chat/app/bootstrap/app_updater.dart';
import 'package:chuk_chat/app/bootstrap/update_check_service.dart';
import 'package:chuk_chat/app/shell/update_banner.dart';
import 'package:chuk_chat/core/diagnostics/build_info.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';
import 'package:chuk_chat/shared/feedback/nice_snackbar.dart';
import 'package:chuk_chat/core/platform/url_launcher_helper.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

class AboutPage extends StatefulWidget {
  const AboutPage({super.key});

  @override
  State<AboutPage> createState() => _AboutPageState();

  static void _openLicenses(
    BuildContext context,
    PackageInfo? info,
    String? version,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _ThemedLicensePage(
          applicationName: info?.appName ?? 'Chuk Chat',
          applicationVersion: version,
          applicationLegalese: '© ${DateTime.now().year} Chuk Chat',
        ),
      ),
    );
  }

  static String _formattedVersion(String version, String buildNumber) {
    final String trimmedBuild = buildNumber.trim();
    if (trimmedBuild.isEmpty || trimmedBuild == version) {
      return version;
    }
    return '$version (build $trimmedBuild)';
  }
}

class _AboutPageState extends State<AboutPage> {
  static final Future<PackageInfo> _packageInfoFuture =
      PackageInfo.fromPlatform();

  int _remainingDeveloperTaps = 3;
  DateTime? _lastDeveloperTapAt;

  Future<void> _handleVersionTap() async {
    await DeveloperOptionsService.initialize();
    if (!mounted) return;

    final l = AppLocalizations.of(context)!;

    if (DeveloperOptionsService.enabledNotifier.value) {
      NiceSnackBar.show(
        context,
        l.devOptionsAlreadyEnabled,
        duration: const Duration(seconds: 1),
      );
      return;
    }

    final now = DateTime.now();
    if (_lastDeveloperTapAt == null ||
        now.difference(_lastDeveloperTapAt!) > const Duration(seconds: 4)) {
      _remainingDeveloperTaps = 3;
    }
    _lastDeveloperTapAt = now;
    _remainingDeveloperTaps -= 1;

    if (_remainingDeveloperTaps <= 0) {
      await DeveloperOptionsService.setEnabled(true);
      if (!mounted) return;
      setState(() {
        _remainingDeveloperTaps = 3;
      });
      NiceSnackBar.show(
        context,
        l.devOptionsEnabled,
        duration: const Duration(seconds: 2),
      );
      return;
    }

    if (!mounted) return;
    final taps = _remainingDeveloperTaps;
    NiceSnackBar.show(
      context,
      l.devOptionsTaps(taps),
      duration: const Duration(seconds: 1),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final m3 = theme.m3;
    final l = AppLocalizations.of(context)!;

    return FloatingPageScaffold(
      appBar: FloatingAppBar(title: Text(l.about)),
      body: FutureBuilder<PackageInfo>(
        future: _packageInfoFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }

          final PackageInfo? info = snapshot.data;
          final String? versionText = info != null
              ? AboutPage._formattedVersion(info.version, info.buildNumber)
              : null;

          return SettingsListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              // Hero header — the icon, the name, the version.
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: ValueListenableBuilder<UpdateInfo?>(
                  valueListenable: UpdateCheckService.updateAvailable,
                  builder: (context, updateInfo, _) {
                    return Column(
                      children: [
                        GestureDetector(
                          onTap: _handleVersionTap,
                          child: Container(
                            width: 88,
                            height: 88,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(
                                kExpressiveOuterRadius,
                              ),
                              color: m3.surfaceContainerHigh,
                            ),
                            child: SvgPicture.asset(
                              'assets/logo.svg',
                              colorFilter: ColorFilter.mode(
                                colorScheme.onSurface,
                                BlendMode.srcIn,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          info?.appName ?? l.chukChat,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.5,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        if (versionText != null) ...[
                          const SizedBox(height: 4),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _handleVersionTap,
                            // The version line is the tap target that unlocks
                            // developer options, so it may not be thinner than
                            // Material's minimum.
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                minHeight: kMinInteractiveDimension,
                              ),
                              child: Center(
                                child: Text(
                                  l.versionText(versionText),
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: m3.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ] else ...[
                          const SizedBox(height: 4),
                          Text(
                            l.versionUnavailable,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: m3.onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (BuildInfo.formatted() != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            l.builtOn(BuildInfo.formatted()!),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: m3.onSurfaceVariant,
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        if (updateInfo != null)
                          ValueListenableBuilder<UpdateStatus>(
                            valueListenable: AppUpdater.instance.status,
                            builder: (context, status, _) {
                              final label = status.phase == UpdatePhase.idle
                                  ? l.updateAvailable(updateInfo.latestVersion)
                                  : updateStatusText(l, updateInfo, status);
                              return Semantics(
                                button: true,
                                label: label,
                                child: GestureDetector(
                                  onTap: AppUpdater.instance.advance,
                                  child: ExpressiveBadge(
                                    label,
                                    tone: m3.primaryContainer,
                                    icon: Icons.system_update_outlined,
                                  ),
                                ),
                              );
                            },
                          )
                        else
                          ExpressiveBadge(
                            'Up to date',
                            tone: m3.successContainer,
                            icon: Icons.check_circle_outline,
                          ),
                      ],
                    );
                  },
                ),
              ),

              const ExpressiveSectionHeader('Links'),
              ExpressiveGroup(
                children: [
                  ExpressiveRow(
                    icon: Icons.article_outlined,
                    title: l.openSourceLicenses,
                    subtitle: l.openSourceLicensesSubtitle,
                    trailing: AppIcon(
                      Icons.chevron_right,
                      size: 20,
                      color: m3.onSurfaceVariant,
                    ),
                    onTap: () =>
                        AboutPage._openLicenses(context, info, versionText),
                  ),
                  ExpressiveRow(
                    icon: Icons.description_outlined,
                    title: l.termsOfService,
                    trailing: AppIcon(
                      Icons.north_east,
                      size: 18,
                      color: m3.onSurfaceVariant,
                    ),
                    onTap: () => unawaited(
                      launchExternalUrl('https://chuk.chat/en/terms/'),
                    ),
                  ),
                  ExpressiveRow(
                    icon: Icons.lock_outline,
                    title: l.privacyPolicy,
                    trailing: AppIcon(
                      Icons.north_east,
                      size: 18,
                      color: m3.onSurfaceVariant,
                    ),
                    onTap: () => unawaited(
                      launchExternalUrl('https://chuk.chat/en/privacy/'),
                    ),
                  ),
                  ExpressiveRow(
                    icon: Icons.code,
                    title: 'GitHub',
                    subtitle: 'chuk-development/chuk_chat',
                    trailing: AppIcon(
                      Icons.north_east,
                      size: 18,
                      color: m3.onSurfaceVariant,
                    ),
                    onTap: () => unawaited(
                      launchExternalUrl(
                        'https://github.com/chuk-development/chuk_chat',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 28),
              Text(
                l.copyrightYear(DateTime.now().year.toString()),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: m3.onSurfaceVariant.withValues(alpha: 0.7),
                  fontSize: 11,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ─── Themed licenses page (unchanged behavior, restyled) ────────────────

class _ThemedLicensePage extends StatefulWidget {
  const _ThemedLicensePage({
    required this.applicationName,
    this.applicationVersion,
    this.applicationLegalese,
  });

  final String applicationName;
  final String? applicationVersion;
  final String? applicationLegalese;

  @override
  State<_ThemedLicensePage> createState() => _ThemedLicensePageState();
}

class _ThemedLicensePageState extends State<_ThemedLicensePage> {
  late final Future<List<_LicensePackage>> _licensesFuture = _loadLicenses();

  Future<List<_LicensePackage>> _loadLicenses() async {
    final List<_LicensePackage> packages = [];
    await for (final LicenseEntry entry in LicenseRegistry.licenses) {
      if (entry.packages.isEmpty) {
        continue;
      }
      final buffer = StringBuffer();
      for (final paragraph in entry.paragraphs) {
        final String text = paragraph.text.trimRight();
        if (text.isEmpty) continue;
        final String indent = ' ' * (paragraph.indent * 2);
        buffer.writeln('$indent$text');
        buffer.writeln();
      }
      final licenseText = buffer.toString().trim();
      for (final packageName in entry.packages) {
        packages.add(_LicensePackage(packageName, licenseText));
      }
    }
    packages.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return packages;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m3 = theme.m3;

    final l = AppLocalizations.of(context)!;

    return FloatingPageScaffold(
      appBar: FloatingAppBar(title: Text(l.licenses)),
      body: FutureBuilder<List<_LicensePackage>>(
        future: _licensesFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(
              child: Text(
                l.unableToLoadLicenses,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: m3.onSurfaceVariant,
                ),
              ),
            );
          }

          final packages = snapshot.data ?? const <_LicensePackage>[];

          // One tile per package. The list is long enough that a builder
          // matters, so every package is its own group of one.
          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(
              16,
              8,
              16,
              24,
            ).add(floatingHeaderInset(context)),
            itemCount: packages.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return _LicenseHeader(
                  applicationName: widget.applicationName,
                  applicationVersion: widget.applicationVersion,
                  applicationLegalese: widget.applicationLegalese,
                );
              }

              final package = packages[index - 1];
              return Padding(
                padding: const EdgeInsets.only(top: 8),
                child: ExpressiveGroup(
                  children: [_LicenseTile(package: package)],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _LicenseTile extends StatelessWidget {
  const _LicenseTile({required this.package});

  final _LicensePackage package;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m3 = theme.m3;
    final String? licenseLabel = _inferLicenseName(package.license);

    return ExpressiveRow(
      title: package.name,
      subtitle: AppLocalizations.of(context)!.tapToViewLicense,
      trailing: licenseLabel == null
          ? AppIcon(Icons.chevron_right, size: 20, color: m3.onSurfaceVariant)
          : ExpressiveBadge(licenseLabel, tone: m3.primaryContainer),
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => _LicenseDetailPage(package: package),
          ),
        );
      },
    );
  }
}

class _LicenseHeader extends StatelessWidget {
  const _LicenseHeader({
    required this.applicationName,
    this.applicationVersion,
    this.applicationLegalese,
  });

  final String applicationName;
  final String? applicationVersion;
  final String? applicationLegalese;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m3 = theme.m3;

    return ExpressiveCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            applicationName,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          if (applicationVersion != null) ...[
            const SizedBox(height: 8),
            Text(
              applicationVersion!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: m3.onSurfaceVariant,
              ),
            ),
          ],
          if (applicationLegalese != null) ...[
            const SizedBox(height: 12),
            Text(
              applicationLegalese!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: m3.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LicensePackage {
  const _LicensePackage(this.name, this.license);

  final String name;
  final String license;
}

class _LicenseDetailPage extends StatelessWidget {
  const _LicenseDetailPage({required this.package});

  final _LicensePackage package;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m3 = theme.m3;

    return FloatingPageScaffold(
      appBar: FloatingAppBar(title: Text(package.name)),
      body: SingleChildScrollView(
        // Plain scroll view, not a SettingsListView: the header inset is not
        // added for it, so it is added here or the licence text starts under
        // the floating header.
        padding: const EdgeInsets.fromLTRB(
          16,
          0,
          16,
          24,
        ).add(floatingHeaderInset(context)),
        child: ExpressiveCard(
          child: SelectableText(
            package.license,
            style: theme.textTheme.bodySmall?.copyWith(
              color: m3.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        ),
      ),
    );
  }
}

String? _inferLicenseName(String text) {
  final lower = text.toLowerCase();
  if (lower.contains('apache license')) {
    if (lower.contains('apache license, version 2.0')) {
      return 'Apache License 2.0';
    }
    return 'Apache License';
  }
  if (lower.contains('mit license')) {
    return 'MIT License';
  }
  if (lower.contains('bsd 2-clause') || lower.contains('bsd 3-clause')) {
    return 'BSD License';
  }
  if (lower.contains('gnu general public license') &&
      lower.contains('lesser')) {
    return 'LGPL';
  }
  if (lower.contains('gnu general public license')) {
    if (lower.contains('version 3')) {
      return 'GPLv3';
    }
    if (lower.contains('version 2')) {
      return 'GPLv2';
    }
    return 'GPL';
  }
  if (lower.contains('mozilla public license')) {
    return 'MPL';
  }
  if (lower.contains('creative commons')) {
    return 'Creative Commons';
  }
  return null;
}
