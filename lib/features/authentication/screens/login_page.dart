import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';

import 'package:chuk_chat/core/diagnostics/startup_trace.dart';
import 'package:chuk_chat/features/authentication/screens/forgot_password_page.dart';
import 'package:chuk_chat/features/authentication/screens/otp_verification_page.dart';
import 'package:chuk_chat/features/authentication/services/auth_service.dart';
import 'package:chuk_chat/core/encryption/encryption_service.dart';
import 'package:chuk_chat/app/config/supabase_config.dart';
import 'package:chuk_chat/features/authentication/widgets/auth_form.dart';
import 'package:chuk_chat/core/data/input_validator.dart';
import 'package:chuk_chat/features/authentication/widgets/password_strength_meter.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/core/platform/url_launcher_helper.dart';
import 'package:chuk_chat/features/payments/widgets/cancel_contract_link.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';
import 'package:chuk_chat/shared/feedback/nice_snackbar.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, this.auth = const AuthService()});

  /// The auth service used to sign in. Injectable so widget tests can supply
  /// a fake that fails without a real Supabase backend — Agents's own
  /// `LoginPage(auth: …)` call sites keep working against upstream's screen.
  final AuthService auth;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _confirmPasswordCtrl = TextEditingController();
  final _displayNameCtrl = TextEditingController();

  final _terms = TapGestureRecognizer()
    ..onTap = () => unawaited(launchExternalUrl('https://chuk.chat/en/terms/'));
  final _privacy = TapGestureRecognizer()
    ..onTap = () =>
        unawaited(launchExternalUrl('https://chuk.chat/en/privacy/'));

  bool _isSubmitting = false;
  bool _isSignInMode = true;
  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;
  bool _agreedToTerms = false;
  bool _confirmedAge = false;
  String? _errorMessage;
  String _currentPassword = '';

  @override
  void initState() {
    super.initState();
    StartupTrace.loginMounted();
    // Listen to password changes for strength meter
    _passwordCtrl.addListener(() {
      setState(() {
        _currentPassword = _passwordCtrl.text;
      });
    });
  }

  @override
  void dispose() {
    _terms.dispose();
    _privacy.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmPasswordCtrl.dispose();
    _displayNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleSubmit() async {
    if (_isSubmitting || _formKey.currentState?.validate() != true) return;
    final l = AppLocalizations.of(context)!;
    if (!_isSignInMode && (!_agreedToTerms || !_confirmedAge)) {
      setState(() {
        _errorMessage = !_agreedToTerms ? l.mustAgreeToTerms : l.mustBe16;
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final email = _emailCtrl.text.trim();
      final password = _passwordCtrl.text.trim();

      if (_isSignInMode) {
        await widget.auth.signInWithPassword(email: email, password: password);
        await EncryptionService.initializeForPassword(password);
        // Chat loading is handled by AppInitializationService via AuthGate.
        // No need to call loadSavedChatsForSidebar() here — it would race
        // with the automatic initialization triggered by the auth state change.
      } else {
        final displayName = _displayNameCtrl.text.trim();
        await widget.auth.signUpWithPassword(
          email: email,
          password: password,
          displayName: displayName.isEmpty ? null : displayName,
        );

        if (!mounted) return;
        // Sign-up succeeded (and the email is new — otherwise
        // signUpWithPassword would have thrown). Move to OTP code entry.
        // The plaintext password is captured by the verify closure so we can
        // initialize the encryption key once the account is confirmed.
        await _openSignupOtpVerification(email: email, password: password);
      }
    } on AuthServiceException catch (error) {
      if (!mounted) return;
      final bool isEmailAlreadyRegistered =
          !_isSignInMode &&
          error.code == AuthServiceException.codeEmailAlreadyRegistered;
      logUserError(error, null, 'login');
      final String text = describeError(context, error.reason);
      if (isEmailAlreadyRegistered) {
        final messenger = ScaffoldMessenger.of(context);
        NiceSnackBar.showOn(messenger, text);
      }
      // The typed email and password stay in their fields (CHAT-434).
      setState(() {
        if (isEmailAlreadyRegistered) {
          _isSignInMode = true;
        }
        _errorMessage = text;
      });
    } catch (error, stack) {
      logUserError(error, stack, 'login');
      if (!mounted) return;
      setState(() => _errorMessage = describeError(context, error));
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  /// Pushes the OTP code-entry page after a successful sign-up. On a valid
  /// code the account is confirmed, the encryption key is initialized with
  /// [password], and we pop back — revealing the signed-in app shell (the
  /// AuthGate has already flipped to its signed-in view underneath this
  /// route). No second login is required.
  Future<void> _openSignupOtpVerification({
    required String email,
    required String password,
  }) async {
    final navigator = Navigator.of(context);
    // The login page may unmount when verification activates a session.
    final auth = widget.auth;
    final l = AppLocalizations.of(context)!;

    await navigator.push(
      MaterialPageRoute<void>(
        builder: (otpContext) => OtpVerificationPage(
          email: email,
          body: l.verifySignupBody(email),
          onSubmit: (code) async {
            await auth.verifySignupOtp(email: email, token: code);
            // Brand-new account: set up the encryption key for the first time.
            await EncryptionService.initializeForPassword(password);
            if (otpContext.mounted &&
                ModalRoute.of(otpContext)?.isCurrent == true) {
              navigator.pop();
            }
          },
          onResend: () => auth.resendSignupOtp(email: email),
        ),
      ),
    );

    // Back from the OTP page without completing (user tapped "use a different
    // email"). Clear sensitive fields so they aren't left populated.
    if (!mounted) return;
    _passwordCtrl.clear();
    _confirmPasswordCtrl.clear();
  }

  void _toggleMode() {
    setState(() {
      _isSignInMode = !_isSignInMode;
      _errorMessage = null;
      _agreedToTerms = false; // Reset checkbox when switching modes
      _confirmedAge = false;
      _confirmPasswordCtrl.clear();
      _obscureConfirmPassword = true;
    });
  }

  String? _validatePassword(String? value) {
    // For sign-in mode, allow any password (backend will validate)
    // For sign-up mode, enforce strong password requirements
    if (value == null || value.isEmpty) {
      return AppLocalizations.of(context)!.enterYourPassword;
    }

    if (!_isSignInMode) {
      // Enforce strong password for sign-up
      return InputValidator.validatePassword(value);
    }

    // For sign-in, just check it's not empty (already done above)
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final iconFg = theme.iconTheme.color ?? Colors.white;
    final l = AppLocalizations.of(context)!;

    return AuthFormPage(
      formKey: _formKey,
      scrollable: true,
      children: [
        Text(
          l.welcomeToChukChat,
          style: theme.textTheme.headlineSmall?.copyWith(color: iconFg),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          _isSignInMode ? l.signInWithEmail : l.createAccountWithEmail,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: iconFg.withValues(alpha: 0.7),
          ),
          textAlign: TextAlign.center,
        ),
        if (SupabaseConfig.isUsingPlaceholderValues) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.orange.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.orange.withValues(alpha: 0.5)),
            ),
            child: Text(
              l.supabaseNotConfigured,
              style: theme.textTheme.bodySmall?.copyWith(
                color: Colors.orange.shade200,
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ],
        const SizedBox(height: 24),
        if (!_isSignInMode) ...[
          TextFormField(
            controller: _displayNameCtrl,
            decoration: InputDecoration(
              labelText: l.displayName,
              hintText: l.howOthersSeeYou,
            ),
            textCapitalization: TextCapitalization.words,
          ),
          const SizedBox(height: 16),
        ],
        Semantics(
          identifier: 'login_email_field',
          child: TextFormField(
            controller: _emailCtrl,
            decoration: InputDecoration(
              labelText: l.email,
              hintText: l.emailPlaceholder,
            ),
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            validator: (value) {
              return InputValidator.validateEmail(value);
            },
          ),
        ),
        const SizedBox(height: 16),
        Semantics(
          identifier: 'login_password_field',
          child: TextFormField(
            controller: _passwordCtrl,
            decoration: InputDecoration(
              labelText: l.password,
              suffixIcon: IconButton(
                icon: AppIcon(
                  _obscurePassword ? Icons.visibility_off : Icons.visibility,
                ),
                onPressed: () {
                  setState(() => _obscurePassword = !_obscurePassword);
                },
              ),
            ),
            obscureText: _obscurePassword,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) {
              if (!_isSubmitting) {
                _handleSubmit();
              }
            },
            validator: _validatePassword,
          ),
        ),
        // Show "Forgot password?" link in sign-in mode
        if (_isSignInMode) ...[
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _isSubmitting
                  ? null
                  : () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const ForgotPasswordPage(),
                        ),
                      );
                    },
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 12,
                ),
              ),
              child: Text(
                l.forgotPassword,
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
          ),
        ],
        // Show password strength meter only in sign-up mode
        if (!_isSignInMode && _currentPassword.isNotEmpty) ...[
          const SizedBox(height: 12),
          PasswordStrengthMeter(password: _currentPassword),
        ],
        if (!_isSignInMode) ...[
          const SizedBox(height: 16),
          Semantics(
            identifier: 'login_confirm_password_field',
            child: TextFormField(
              controller: _confirmPasswordCtrl,
              decoration: InputDecoration(
                labelText: l.confirmPassword,
                suffixIcon: IconButton(
                  icon: AppIcon(
                    _obscureConfirmPassword
                        ? Icons.visibility_off
                        : Icons.visibility,
                  ),
                  onPressed: () {
                    setState(
                      () => _obscureConfirmPassword = !_obscureConfirmPassword,
                    );
                  },
                ),
              ),
              obscureText: _obscureConfirmPassword,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) {
                if (!_isSubmitting) {
                  _handleSubmit();
                }
              },
              validator: (value) {
                if (value == null || value.isEmpty) {
                  return l.pleaseConfirmPassword;
                }
                if (value.trim() != _passwordCtrl.text.trim()) {
                  return l.passwordsDoNotMatch;
                }
                return null;
              },
            ),
          ),
        ],
        if (_errorMessage != null) ...[
          const SizedBox(height: 16),
          Text(
            _errorMessage!,
            style: theme.textTheme.bodySmall?.copyWith(color: Colors.redAccent),
          ),
        ],
        if (!_isSignInMode) ...[
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(
                value: _agreedToTerms,
                onChanged: (bool? value) {
                  setState(() {
                    _agreedToTerms = value ?? false;
                  });
                },
                activeColor: theme.colorScheme.primary,
                fillColor: WidgetStateProperty.resolveWith<Color>((states) {
                  if (states.contains(WidgetState.selected)) {
                    return theme.colorScheme.primary;
                  }
                  return Colors.transparent;
                }),
                side: BorderSide(
                  color: iconFg.withValues(alpha: 0.5),
                  width: 2,
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 12.0),
                  child: RichText(
                    text: TextSpan(
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: iconFg.withValues(alpha: 0.7),
                      ),
                      children: [
                        TextSpan(text: l.agreeToTerms),
                        TextSpan(
                          text: l.termsOfService,
                          style: TextStyle(
                            color: theme.colorScheme.primary,
                            decoration: TextDecoration.underline,
                          ),
                          recognizer: _terms,
                        ),
                        TextSpan(text: l.andText),
                        TextSpan(
                          text: l.privacyPolicy,
                          style: TextStyle(
                            color: theme.colorScheme.primary,
                            decoration: TextDecoration.underline,
                          ),
                          recognizer: _privacy,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Checkbox(
                value: _confirmedAge,
                onChanged: (bool? value) {
                  setState(() {
                    _confirmedAge = value ?? false;
                  });
                },
                activeColor: theme.colorScheme.primary,
                fillColor: WidgetStateProperty.resolveWith<Color>((states) {
                  if (states.contains(WidgetState.selected)) {
                    return theme.colorScheme.primary;
                  }
                  return Colors.transparent;
                }),
                side: BorderSide(
                  color: iconFg.withValues(alpha: 0.5),
                  width: 2,
                ),
              ),
              Expanded(
                child: Text(
                  l.confirmAge16,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: iconFg.withValues(alpha: 0.7),
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 24),
        Semantics(
          identifier: 'login_submit_button',
          child: AuthSubmitButton(
            busy: _isSubmitting,
            onPressed: _isSignInMode || (_agreedToTerms && _confirmedAge)
                ? _handleSubmit
                : null,
            label: _isSignInMode ? l.signIn : l.createAccount,
          ),
        ),
        const SizedBox(height: 16),
        TextButton(
          onPressed: _isSubmitting ? null : _toggleMode,
          child: Text(_isSignInMode ? l.noAccountSignUp : l.haveAccountSignIn),
        ),
        // § 312k BGB and Art. 11a withdrawal: both links must work
        // without a sign-in, so a small footer line sits on this page too.
        const SizedBox(height: 24),
        const ContractFooterLinks(),
      ],
    );
  }
}
