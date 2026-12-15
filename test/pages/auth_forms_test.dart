import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/authentication/screens/forgot_password_page.dart';
import 'package:chuk_chat/features/authentication/screens/login_page.dart';
import 'package:chuk_chat/features/authentication/screens/otp_verification_page.dart';
import 'package:chuk_chat/features/authentication/screens/set_new_password_page.dart';
import 'package:chuk_chat/features/authentication/services/auth_service.dart';

import '../layout/layout_harness.dart';
import '../support/test_app.dart';

class _PendingLogin extends AuthService {
  final response = Completer<void>();
  int attempts = 0;

  @override
  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) {
    attempts++;
    return response.future;
  }
}

OtpVerificationPage _otp({
  Future<void> Function(String)? verify,
  Future<void> Function()? resend,
}) => OtpVerificationPage(
  email: 'test@example.com',
  body: 'Enter the code we sent to test@example.com.',
  onSubmit: verify ?? (_) async {},
  onResend: resend ?? () async {},
);

void main() {
  for (final page in [
    const LoginPage(),
    const ForgotPasswordPage(),
    _otp(),
    const SetNewPasswordPage(),
  ]) {
    testWidgets(
      '${page.runtimeType} keeps the original form and submit button',
      (tester) async {
        await pumpAt(tester, page, size: const Size(1024, 850), textScale: 1.0);
        expect(tester.getSize(find.byType(Card)).width, 400);
        expect(tester.getSize(find.byType(ElevatedButton)).height, 48);
        expect(
          find.byType(SingleChildScrollView),
          page is LoginPage ? findsOneWidget : findsNothing,
        );
        await unpump(tester);
      },
    );
  }

  testWidgets('a late sign-in error does not update a disposed login page', (
    tester,
  ) async {
    final auth = _PendingLogin();
    await tester.pumpWidget(testApp(LoginPage(auth: auth)));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).first,
      'test@example.com',
    );
    await tester.enterText(find.byType(TextFormField).last, 'password');
    await tester.tap(find.text('Sign in'));
    await tester.tap(find.text('Sign in'));
    expect(auth.attempts, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    auth.response.completeError(const AuthServiceException(message: 'Failed'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('signup requires both consents and a confirmation field', (
    tester,
  ) async {
    await tester.pumpWidget(testApp(const LoginPage()));
    await tester.pumpAndSettle();
    final toggle = find.text("Don't have an account? Sign up");
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    expect(
      find.bySemanticsIdentifier('login_confirm_password_field'),
      findsOneWidget,
    );
    final checkboxes = find.byType(Checkbox);
    bool canSubmit() =>
        tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed !=
        null;
    for (final checkbox in [checkboxes.first, checkboxes.last]) {
      expect(canSubmit(), isFalse);
      await tester.ensureVisible(checkbox);
      await tester.tap(checkbox);
      await tester.pumpAndSettle();
    }
    expect(canSubmit(), isTrue);
  });

  testWidgets('verification is single-flight and blocks resending until done', (
    tester,
  ) async {
    final response = Completer<void>();
    final codes = <String>[];
    var resends = 0;
    await tester.pumpWidget(
      testApp(
        _otp(
          resend: () async {
            resends++;
          },
          verify: (code) {
            codes.add(code);
            return response.future;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 60));
    await tester.enterText(find.byType(TextFormField), '012345');
    // Simulate two events before Flutter rebuilds the disabled button.
    await tester.tap(find.text('Verify'));
    await tester.tap(find.text('Verify'));
    await tester.pump();

    expect(codes, ['012345']);
    await tester.tap(find.text('Resend code'));
    await tester.pump();
    expect(resends, 0);
    response.completeError(
      const AuthServiceException(
        message: 'Expired',
        code: AuthServiceException.codeOtpInvalidOrExpired,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('invalid or has expired'), findsOneWidget);
    await tester.tap(find.text('Resend code'));
    await tester.pump();
    expect(resends, 1);
    await unpump(tester);
  });

  testWidgets('resend blocks keyboard verification and resets the cooldown', (
    tester,
  ) async {
    final response = Completer<void>();
    var verifies = 0;
    await tester.pumpWidget(
      testApp(
        _otp(verify: (_) async => verifies++, resend: () => response.future),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 60));
    await tester.tap(find.text('Resend code'));
    await tester.pump();
    await tester.enterText(find.byType(TextFormField), '123456');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(verifies, 0);
    await tester.tap(find.text('Verify'));
    await tester.pump();
    expect(verifies, 0);
    response.complete();
    await tester.pump();
    expect(find.text('Resend code in 60s'), findsOneWidget);
    expect(
      tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
      isNotNull,
    );
    await unpump(tester);
  });
}
