// lib/features/artifacts/html/artifact_navigation.dart
//
// Navigation rules for the native artifact WebViews.
//
// Inside the view only the artifact may load: `about:` (srcdoc), `data:`,
// `blob:` and the pages and libraries of this app's loopback server. Every
// other navigation is cancelled, in the main frame and in sub frames.
//
// A web link is not opened at once. The app shows it in a message with an
// "Open" button, so a script cannot open the browser by itself (a
// navigation to `https://host/?data=...` would carry data out).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:chuk_chat/shared/feedback/app_notification.dart';

/// True when [url] may load inside the artifact WebView.
/// [ownsUrl] tells if a URL belongs to the app's own loopback server.
bool artifactNavigationAllowed(Uri? url, bool Function(Uri url) ownsUrl) {
  if (url == null) return true;
  final String scheme = url.scheme.toLowerCase();
  if (scheme.isEmpty ||
      scheme == 'about' ||
      scheme == 'data' ||
      scheme == 'blob') {
    return true;
  }
  return (scheme == 'http' || scheme == 'https') && ownsUrl(url);
}

/// True when a cancelled navigation is a web link worth offering.
bool isOfferableWebLink(Uri? url) {
  if (url == null) return false;
  final String scheme = url.scheme.toLowerCase();
  return (scheme == 'http' || scheme == 'https') && url.host.isNotEmpty;
}

DateTime _lastOffer = DateTime.fromMillisecondsSinceEpoch(0);

/// Shows a blocked web link with an "Open" button. At most one offer per
/// second, so a page that loops on navigations cannot flood the screen.
void offerExternalLink(BuildContext context, Uri url) {
  if (!isOfferableWebLink(url)) return;
  final DateTime now = DateTime.now();
  if (now.difference(_lastOffer) < const Duration(seconds: 1)) return;
  _lastOffer = now;
  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  AppNotifications.showOn(
    messenger,
    'Link: ${url.host}',
    duration: const Duration(seconds: 6),
    actionLabel: 'Open',
    onAction: () {
      unawaited(launchUrl(url, mode: LaunchMode.externalApplication));
    },
  );
}
