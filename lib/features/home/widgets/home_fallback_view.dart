// lib/features/home/widgets/home_fallback_view.dart
//
// Home without a WebView (docs/HOME_HTML.md §6): under `flutter test`, on
// the web, and on Linux without WebKit. A plain list of the widgets, so the
// page is never blank and a test can see what Home holds.

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/dashboard/widgets/dashboard_card.dart'
    show dashboardCardFill, kDashboardCardRadius;
import 'package:chuk_chat/features/home/models/home_document.dart';
import 'package:chuk_chat/features/home/services/home_controller.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

class HomeFallbackView extends StatelessWidget {
  const HomeFallbackView({super.key, required this.controller});

  final HomeController controller;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations? l = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, _) {
        final HomeDocument doc = controller.document;
        return ListView(
          key: const ValueKey<String>('home-fallback'),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: <Widget>[
            if (doc.widgets.isEmpty)
              _Card(
                title: l?.dashEmptyTitle ?? 'Your Home is empty',
                body: l?.homeEmptyBody ?? '',
              ),
            for (final HomeWidget w in doc.widgets)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _Card(
                  key: ValueKey<String>('home-fallback-${w.id}'),
                  title: w.title,
                  body: '',
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({super.key, required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: dashboardCardFill(theme),
        borderRadius: BorderRadius.circular(kDashboardCardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
          ),
          if (body.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              body,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.m3.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
