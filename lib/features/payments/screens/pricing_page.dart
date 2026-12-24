// Agents stubbed this screen out (`ComingSoonPage(title: 'Plans')`) because a
// self-hosted agent has no subscription. The merged app keeps upstream's real
// Stripe pricing page; the stub is dropped.
import 'dart:convert';

import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/features/payments/screens/usage_details_page.dart';
import 'package:chuk_chat/features/agents/services/agents_plans.dart';
import 'package:chuk_chat/core/network/api_config_service.dart';
import 'package:chuk_chat/core/network/http_status_error.dart';
import 'package:chuk_chat/core/database/supabase_service.dart';
import 'package:chuk_chat/features/payments/services/usage_logs_service.dart';
import 'package:chuk_chat/features/authentication/services/user_status_service.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/features/settings/widgets/expressive_settings.dart';
import 'package:chuk_chat/features/agents/hosts/agents_cloud_box_addon.dart';
import 'package:chuk_chat/features/agents/hosts/agents_cloud_box_billing_sheets.dart'
    show showCloudBoxBookSheet;
import 'package:chuk_chat/features/payments/widgets/credit_display.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/layout/floating_app_bar.dart';

import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';
import 'package:chuk_chat/features/payments/widgets/cancel_contract_link.dart';
import 'package:chuk_chat/features/settings/widgets/settings_list_view.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

final SupabaseClient _supabase = Supabase.instance.client;

// API base URL — resolved from ApiConfigService (debug → local, release → production)
final String _apiBaseUrl = ApiConfigService.apiBaseUrl;

/// A billing step that failed. [message] is a plain sentence for people
/// and may be shown as it is (CHAT-434). `toString` is the same sentence, so
/// callers that still print the error show nothing technical.
class BillingException implements UserFacingException {
  const BillingException(this.message, {this.alreadySubscribed = false});

  final String message;

  /// The server says this account has a subscription already.
  final bool alreadySubscribed;

  @override
  String get userMessage => message;

  @override
  String toString() => message;
}

const BillingException _browserDidNotOpen = BillingException(
  'The page did not open in your browser. Try again, or check that a '
  'browser is set up on this device.',
);

Future<void> _launchExternalUrl(String url) async {
  final Uri? uri = Uri.tryParse(url);
  if (uri == null) throw _browserDidNotOpen;

  final bool didLaunch = await launchUrl(
    uri,
    mode: LaunchMode.externalApplication,
  );
  if (!didLaunch) throw _browserDidNotOpen;
}

/// Opens a Stripe payment page (e.g. a cloud computer invoice that needs a
/// 3-D Secure confirmation) in the browser, like the checkout.
Future<void> openCloudBoxPaymentPage(String url) => _launchExternalUrl(url);

Future<String> _getAccessToken() async {
  final session =
      await SupabaseService.refreshSession() ?? _supabase.auth.currentSession;
  if (session == null) {
    // Classified as "signed out"; the status is never shown.
    throw const HttpStatusError(401, where: 'billing session');
  }
  return session.accessToken;
}

/// Opens the Stripe checkout. Without [planId] and [cloudBoxSize] it is the
/// Plus plan; with a plan id (`agents_20`, ...) the server maps the id to its
/// configured price id, and [cloudBoxSize] (`s`, `m`, ...) adds the cloud
/// computer add-on (also alone). The app never holds a Stripe price id.
Future<void> startCheckout({String? planId, String? cloudBoxSize}) async {
  final token = await _getAccessToken();

  final response = await http.post(
    Uri.parse('$_apiBaseUrl/v1/stripe/create-checkout-session'),
    headers: {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
    },
    body: switch (agentsCheckoutBody(
      planId: planId,
      cloudBoxSize: cloudBoxSize,
    )) {
      final Map<String, dynamic> body => jsonEncode(body),
      null => null,
    },
  );

  if (response.statusCode == 409) {
    throw const BillingException(
      'You already have an active subscription.',
      alreadySubscribed: true,
    );
  }
  if (response.statusCode != 200) {
    throw HttpStatusError(response.statusCode, where: 'checkout session');
  }

  final data = jsonDecode(response.body);
  final checkoutUrl = data['checkout_url'] as String?;

  if (checkoutUrl == null) {
    throw const BillingException(
      'The payment page did not open. Try again in a moment.',
    );
  }

  await _launchExternalUrl(checkoutUrl);
}

Future<void> openBillingPortal() async {
  final token = await _getAccessToken();

  final response = await http.post(
    Uri.parse('$_apiBaseUrl/v1/stripe/create-portal-session'),
    headers: {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
    },
  );

  if (response.statusCode == 404) {
    throw const BillingException(
      'There is no subscription on this account yet. Choose a plan first.',
    );
  }

  if (response.statusCode != 200) {
    throw HttpStatusError(response.statusCode, where: 'portal session');
  }

  final data = jsonDecode(response.body);
  final portalUrl = data['portal_url'] as String?;

  if (portalUrl == null) {
    throw const BillingException(
      'The billing page did not open. Try again in a moment.',
    );
  }

  await _launchExternalUrl(portalUrl);
}

Future<void> syncSubscription() async {
  final token = await _getAccessToken();

  final response = await http.post(
    Uri.parse('$_apiBaseUrl/v1/stripe/sync-subscription'),
    headers: {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
    },
  );

  if (response.statusCode != 200) {
    throw HttpStatusError(response.statusCode, where: 'sync subscription');
  }
}

/// Always a live read — used before opening Stripe checkout, where a stale
/// answer would let a subscriber buy a second subscription.
Future<Map<String, dynamic>> getUserStatus() async {
  final Map<String, dynamic>? status = await UserStatusService.refresh();
  if (status == null) {
    throw const BillingException(
      'Your plan could not be checked. Try again in a moment.',
    );
  }
  return status;
}

class PricingPage extends StatefulWidget {
  const PricingPage({super.key, this.initialCloudBoxSize});

  /// Pre-selects this cloud computer size (the "book later" path for a user
  /// without a subscription). Null keeps the recommended size.
  final String? initialCloudBoxSize;

  @override
  State<PricingPage> createState() => _PricingPageState();
}

class _PricingPageState extends State<PricingPage> with WidgetsBindingObserver {
  Map<String, dynamic>? _userStatus;
  bool _isLoading = true;
  bool _isProcessing = false;
  bool _agreedToTerms = false;

  /// The Sidekicks plans (CHAT-164), only in the Agents build. The defaults
  /// show at once; the server's list replaces them when it arrives.
  List<AgentsPlan> _agentsPlans = kAgentsPlanDefaults;

  /// The cloud computer add-on: its sizes, whether it goes into the checkout
  /// (on by default, the user can untick it) and the chosen size.
  List<AgentsCloudBoxSize> _cloudBoxSizes = kAgentsCloudBoxSizeDefaults;
  bool _cloudBoxOn = true;
  late String _cloudBoxSizeId =
      widget.initialCloudBoxSize ??
      defaultCloudBoxSize(kAgentsCloudBoxSizeDefaults).id;

  AgentsCloudBoxSize? get _cloudBoxChoice => _cloudBoxOn
      ? (cloudBoxSizeById(_cloudBoxSizes, _cloudBoxSizeId) ??
            defaultCloudBoxSize(_cloudBoxSizes))
      : null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadUserStatus();
    if (kFeatureAgents) _loadAgentsPlans();
    // Warm the "Open usage details" page: with a cache this is one small
    // request; it starts after the first frame so it never slows this page.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => UsageLogsService.prefetch(),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Refresh when user returns from browser (Stripe checkout/portal)
    if (state == AppLifecycleState.resumed) {
      // Coming back from Stripe: the plan may have changed one second ago,
      // so this path ignores the cache window.
      _loadUserStatus(force: true);
    }
  }

  /// Cache-first. A returning subscriber sees their plan immediately; the
  /// spinner is only for a cold cache.
  Future<void> _loadUserStatus({bool force = false}) async {
    final Map<String, dynamic>? cached = UserStatusService.status.value;
    if (cached != null) {
      setState(() {
        _userStatus = cached;
        _isLoading = false;
      });
    } else if (_userStatus == null) {
      // Spinner only on a cold cache. A forced refresh keeps the plan on
      // screen and swaps it when the fresh answer arrives.
      setState(() => _isLoading = true);
    }

    try {
      final status = await UserStatusService.load(forceRefresh: force);
      if (!mounted) return;
      setState(() {
        _userStatus = status ?? _userStatus;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      if (kDebugMode) {
        debugPrint('Error loading user status: $error');
      }
    }
  }

  Future<void> _loadAgentsPlans() async {
    final AgentsPlanCatalog catalog = await fetchAgentsPlanCatalog();
    if (!mounted) return;
    setState(() {
      _agentsPlans = catalog.plans;
      _cloudBoxSizes = catalog.cloudBoxSizes;
      if (cloudBoxSizeById(_cloudBoxSizes, _cloudBoxSizeId) == null) {
        _cloudBoxSizeId = defaultCloudBoxSize(_cloudBoxSizes).id;
      }
    });
  }

  Future<void> _handleSubscribe({String? planId, String? cloudBoxSize}) async {
    if (_isProcessing) return;

    if (!_agreedToTerms) {
      _showError(AppLocalizations.of(context)!.agreeToTermsFirst);
      return;
    }

    setState(() => _isProcessing = true);
    try {
      // Re-check subscription status before opening checkout to prevent
      // duplicate subscriptions (server also checks, this is defense in depth)
      final freshStatus = await getUserStatus();
      if (!mounted) return;
      if (freshStatus['has_subscription'] == true) {
        setState(() {
          _userStatus = freshStatus;
          _isProcessing = false;
        });
        _showError(AppLocalizations.of(context)!.alreadySubscribed);
        return;
      }

      await startCheckout(planId: planId, cloudBoxSize: cloudBoxSize);

      // Wait a bit and refresh
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) _loadUserStatus();
      });
    } catch (error, stack) {
      if (!mounted) return;
      // The terms tick and the chosen plan stay as they were (CHAT-434).
      if (error is BillingException && error.alreadySubscribed) {
        // Server confirmed subscription exists — refresh UI
        _loadUserStatus();
        _showError(error.message);
        return;
      }
      showErrorNotice(
        context,
        error,
        stack: stack,
        what: 'The checkout did not open.',
        onRetry: () =>
            _handleSubscribe(planId: planId, cloudBoxSize: cloudBoxSize),
      );
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _handleManageBilling() async {
    if (_isProcessing) return;

    setState(() => _isProcessing = true);
    try {
      await openBillingPortal();

      // Wait and refresh
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) _loadUserStatus();
      });
    } catch (error, stack) {
      if (!mounted) return;
      showErrorNotice(
        context,
        error,
        stack: stack,
        what: 'The billing page did not open.',
        onRetry: _handleManageBilling,
      );
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  void _showError(String message) {
    AppNotifications.show(
      context,
      message,
      kind: AppNotificationKind.error,
      duration: Duration(seconds: 3),
    );
  }

  void _openUsageDetails() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const UsageDetailsPage()),
    );
  }

  /// The three Sidekicks plans, one consent row and one choose button each.
  List<Widget> _agentsPlanSection(AppLocalizations l) {
    final bool paymentsDisabled = !kFeaturePaymentsDirect;
    final List<String> names = [
      l.agentsPlanSmall,
      l.agentsPlanMedium,
      l.agentsPlanLarge,
    ];
    final List<String> creditFallback = [
      l.agentsPlanCreditSmall,
      l.agentsPlanCreditMedium,
      l.agentsPlanCreditLarge,
    ];
    return [
      ExpressiveSectionHeader(l.agentsPlansHeader),
      ExpressiveInfoCard(text: l.agentsPlansIntro),
      const SizedBox(height: 12),
      for (var i = 0; i < _agentsPlans.length; i++) ...[
        _PlanCard(
          key: ValueKey('agents_plan_${_agentsPlans[i].id}'),
          title: names[i.clamp(0, names.length - 1)],
          price: l.agentsPlanPrice('${_agentsPlans[i].priceEur}'),
          features: [
            switch (_agentsPlans[i].creditEur) {
              final num credit => l.agentsPlanCredit(
                formatEuroAmount(credit, l.locale.languageCode),
              ),
              null => creditFallback[i.clamp(0, creditFallback.length - 1)],
            },
          ],
          highlighted: false,
          child: paymentsDisabled
              ? null
              : Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Plan plus add-on, so the sum is never a surprise.
                      Text(
                        agentsTotalLine(l, _agentsPlans[i], _cloudBoxChoice),
                        key: ValueKey('agents_total_${_agentsPlans[i].id}'),
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.tonal(
                        onPressed: _isProcessing || !_agreedToTerms
                            ? null
                            : () => _handleSubscribe(
                                planId: _agentsPlans[i].id,
                                cloudBoxSize: _cloudBoxChoice?.id,
                              ),
                        child: Text(l.agentsPlanChoose),
                      ),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 12),
      ],
      // The cloud computer: an optional add-on with its own price,
      // pre-selected, which the user can switch off.
      AgentsCloudBoxAddonCard(
        sizes: _cloudBoxSizes,
        enabled: _cloudBoxOn,
        selectedId: _cloudBoxSizeId,
        onEnabledChanged: paymentsDisabled
            ? null
            : (bool on) => setState(() => _cloudBoxOn = on),
        onSizeChanged: (AgentsCloudBoxSize size) =>
            setState(() => _cloudBoxSizeId = size.id),
      ),
      const SizedBox(height: 12),
      if (!paymentsDisabled) ...[
        _consentRow(l, onAccent: false),
        const SizedBox(height: 16),
      ],
    ];
  }

  /// The consent checkbox with the withdrawal and terms links. On the accent
  /// card it draws white; elsewhere it takes the theme's colours.
  Widget _consentRow(AppLocalizations l, {required bool onAccent}) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final Color text = onAccent
        ? Colors.white.withValues(alpha: 0.9)
        : colorScheme.onSurfaceVariant;
    final Color link = onAccent ? Colors.white : colorScheme.primary;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 24,
          height: 24,
          child: Checkbox(
            value: _agreedToTerms,
            onChanged: (value) {
              setState(() => _agreedToTerms = value ?? false);
            },
            side: onAccent
                ? BorderSide(
                    color: Colors.white.withValues(alpha: 0.8),
                    width: 1.5,
                  )
                : null,
            checkColor: onAccent ? colorScheme.onPrimary : null,
            fillColor: onAccent
                ? WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return Colors.white;
                    }
                    return Colors.transparent;
                  })
                : null,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: GestureDetector(
            onTap: () {
              setState(() => _agreedToTerms = !_agreedToTerms);
            },
            child: Text.rich(
              TextSpan(
                style: TextStyle(color: text, fontSize: 12, height: 1.4),
                children: [
                  TextSpan(text: l.immediateAccessAck),
                  TextSpan(
                    text: l.rightOfWithdrawal,
                    style: TextStyle(
                      color: link,
                      decoration: TextDecoration.underline,
                      fontWeight: FontWeight.w600,
                    ),
                    recognizer: TapGestureRecognizer()
                      ..onTap = () => _launchExternalUrl(
                        legalPageUrl(l.locale.languageCode, 'cancellation'),
                      ),
                  ),
                  TextSpan(text: l.onceServiceBegins),
                  TextSpan(
                    text: l.termsOfService,
                    style: TextStyle(
                      color: link,
                      decoration: TextDecoration.underline,
                      fontWeight: FontWeight.w600,
                    ),
                    recognizer: TapGestureRecognizer()
                      ..onTap = () => _launchExternalUrl(
                        legalPageUrl(l.locale.languageCode, 'terms'),
                      ),
                  ),
                  TextSpan(text: l.consentTermsSuffix),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final m3 = theme.m3;
    final bool paymentsDisabled = !kFeaturePaymentsDirect;
    final l = AppLocalizations.of(context)!;

    if (_isLoading) {
      return FloatingPageScaffold(
        appBar: FloatingAppBar(title: Text(l.subscription)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final hasSubscription = _userStatus?['has_subscription'] == true;
    final currentPlan = _userStatus?['current_plan'] as String?;

    return FloatingPageScaffold(
      appBar: FloatingAppBar(title: Text(l.subscription)),
      body: SettingsListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          // ── Credits ────────────────────────────────────────────
          const ExpressiveSectionHeader('Credits'),
          ExpressiveCard(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const CreditDisplay(),
                const SizedBox(height: 12),
                Text(
                  l.openUsageDetailsInfo,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: m3.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                // Full width rather than hugging the left edge — it is the
                // only action in this section, so it should not read as an
                // afterthought parked under the paragraph.
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    icon: const AppIcon(Icons.query_stats, size: 18),
                    label: Text(l.openUsageDetails),
                    onPressed: _openUsageDetails,
                  ),
                ),
              ],
            ),
          ),

          // ── Plans ──────────────────────────────────────────────
          const ExpressiveSectionHeader('Plans'),

          // Payments-disabled notice
          if (paymentsDisabled) ...[
            ExpressiveInfoCard(text: l.paymentsDisabledInBuild),
            const SizedBox(height: 12),
          ],

          // Active plan card (if subscribed)
          if (hasSubscription)
            _PlanCard(
              title: currentPlan ?? l.plus,
              price: l.pricePerMonth,
              features: [l.monthlyCredits, l.unusedCreditsExpire],
              badgeLabel: l.active,
              badgeTone: Theme.of(context).m3.successContainer,
              highlighted: false,
              child: !paymentsDisabled
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _isProcessing
                              ? null
                              : _handleManageBilling,
                          icon: _isProcessing
                              ? const SizedBox(
                                  height: 18,
                                  width: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      Colors.white,
                                    ),
                                  ),
                                )
                              : const AppIcon(Icons.credit_card, size: 18),
                          label: Text(
                            _isProcessing ? l.opening : l.manageBilling,
                          ),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          l.manageBillingSubtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: Colors.white.withValues(alpha: 0.8),
                          ),
                        ),
                      ],
                    )
                  : null,
            ),

          if (hasSubscription) const SizedBox(height: 16),

          // Sidekicks plans and the cloud computer add-on (Agents build).
          if (kFeatureAgents && !hasSubscription) ..._agentsPlanSection(l),

          // A subscriber without the add-on can book it now (pro rata).
          if (kFeatureAgents &&
              hasSubscription &&
              !paymentsDisabled &&
              agentsPlanIncludesCloudBox(_userStatus) == false) ...[
            ExpressiveGroup(
              children: [
                ExpressiveRow(
                  key: const ValueKey('pricing_book_cloud_box'),
                  icon: Icons.cloud_outlined,
                  title: l.cloudBoxBook,
                  subtitle: l.cloudBoxBookSubtitle(
                    formatEuroAmount(
                      _cloudBoxSizes.first.priceEur,
                      l.locale.languageCode,
                    ),
                  ),
                  onTap: () async {
                    final bool booked = await showCloudBoxBookSheet(
                      context,
                      sizes: _cloudBoxSizes,
                    );
                    if (booked && mounted) _loadUserStatus(force: true);
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
          ],

          // Plus plan subscribe card (if not already subscribed)
          if (!hasSubscription)
            _PlanCard(
              title: l.plus,
              price: '€20/month',
              features: [
                l.getCreditsMonthly,
                l.accessAllModels,
                l.imageGeneration,
                l.voiceMode,
                l.textChatReasoning,
              ],
              badgeLabel: 'Popular',
              badgeTone: Theme.of(context).m3.primaryContainer,
              highlighted: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      l.creditsExplanation,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Colors.white.withValues(alpha: 0.85),
                      ),
                    ),
                  ),
                  if (!paymentsDisabled) ...[
                    const SizedBox(height: 16),
                    // Consent checkbox — inline rich text with terms + withdrawal links.
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 24,
                          height: 24,
                          child: Checkbox(
                            value: _agreedToTerms,
                            onChanged: (value) {
                              setState(() => _agreedToTerms = value ?? false);
                            },
                            side: BorderSide(
                              color: Colors.white.withValues(alpha: 0.8),
                              width: 1.5,
                            ),
                            checkColor: colorScheme.onPrimary,
                            fillColor: WidgetStateProperty.resolveWith((
                              states,
                            ) {
                              if (states.contains(WidgetState.selected)) {
                                return Colors.white;
                              }
                              return Colors.transparent;
                            }),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: GestureDetector(
                            onTap: () {
                              setState(() => _agreedToTerms = !_agreedToTerms);
                            },
                            child: Text.rich(
                              TextSpan(
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.9),
                                  fontSize: 12,
                                  height: 1.4,
                                ),
                                children: [
                                  TextSpan(text: l.immediateAccessAck),
                                  TextSpan(
                                    text: l.rightOfWithdrawal,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      decoration: TextDecoration.underline,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    recognizer: TapGestureRecognizer()
                                      ..onTap = () => _launchExternalUrl(
                                        legalPageUrl(
                                          l.locale.languageCode,
                                          'cancellation',
                                        ),
                                      ),
                                  ),
                                  TextSpan(text: l.onceServiceBegins),
                                  TextSpan(
                                    text: l.termsOfService,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      decoration: TextDecoration.underline,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    recognizer: TapGestureRecognizer()
                                      ..onTap = () => _launchExternalUrl(
                                        legalPageUrl(
                                          l.locale.languageCode,
                                          'terms',
                                        ),
                                      ),
                                  ),
                                  TextSpan(text: l.consentTermsSuffix),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _isProcessing || !_agreedToTerms
                            ? null
                            : _handleSubscribe,
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: colorScheme.primary,
                          disabledBackgroundColor: Colors.white.withValues(
                            alpha: 0.35,
                          ),
                          disabledForegroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                          elevation: 0,
                        ),
                        child: _isProcessing
                            ? SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    colorScheme.primary,
                                  ),
                                ),
                              )
                            : Text(
                                l.subscribeNow,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 15,
                                ),
                              ),
                      ),
                    ),
                  ],
                ],
              ),
            ),

          // ── Cancellation (§ 312k BGB) and withdrawal (Art. 11a) ──
          // Always visible, also without a subscription in this account:
          // the form works for any contract and needs no sign-in.
          const SizedBox(height: 16),
          const ContractFooterLinks(),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

// ─── Reusable private pieces ─────────────────────────────────────────────

class _PlanCard extends StatelessWidget {
  final String title;
  final String price;
  final List<String> features;
  final String? badgeLabel;

  /// Background of the badge. Null keeps the neutral pill.
  final Color? badgeTone;
  final bool highlighted;
  final Widget? child;

  const _PlanCard({
    super.key,
    required this.title,
    required this.price,
    required this.features,
    required this.highlighted,
    this.badgeLabel,
    this.badgeTone,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final m3 = theme.m3;

    // Highlighted plans get the gradient treatment; others surfaceContainer.
    final BoxDecoration decoration = highlighted
        ? BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [m3.primaryContainer, m3.tertiaryContainer],
            ),
          )
        : BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            color: m3.surfaceContainer,
          );

    final Color titleColor = highlighted ? Colors.white : colorScheme.onSurface;
    final Color priceColor = highlighted ? Colors.white : colorScheme.onSurface;
    final Color featureColor = highlighted
        ? Colors.white.withValues(alpha: 0.9)
        : m3.onSurfaceVariant;
    final Color checkColor = highlighted ? Colors.white : colorScheme.primary;

    return Container(
      decoration: decoration,
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: titleColor,
                  ),
                ),
              ),
              if (badgeLabel != null)
                ExpressiveBadge(badgeLabel!, tone: badgeTone),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            price,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: priceColor,
            ),
          ),
          const SizedBox(height: 16),
          for (final feature in features)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppIcon(Icons.check_circle, size: 16, color: checkColor),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      feature,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: featureColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ?child,
        ],
      ),
    );
  }
}
