// lib/features/office/office_config.dart
//
// Build-time settings of Chuk Office inside the app (docs/OFFICE.md).

import 'package:flutter/widgets.dart';

/// The sync server of Chuk Office. The web bundle gets the same value at
/// build time (scripts/build_office_bundle.sh, `VITE_OFFICE_SERVER`). The
/// editor works offline without it; the server is not deployed yet.
const String kOfficeSyncUrl = String.fromEnvironment(
  'OFFICE_SYNC_URL',
  defaultValue: 'wss://office.chuk.chat',
);

/// Where the page loads the WASM modules that the app bundle leaves out
/// (pandoc for odt, the Typst compiler for PDF; docs/OFFICE.md, "Bundle
/// size"). Sent to the page with `setConfig`. Must end with `/`. An
/// `http://` value (local tests) is added to the page's CSP.
const String kOfficeAssetBaseUrl = String.fromEnvironment(
  'OFFICE_ASSET_BASE_URL',
  defaultValue: 'https://office.chuk.chat/assets/',
);

/// The public origin of share links made in the app (SEC-02). The page
/// itself runs on the loopback bundle server, so it must never build a link
/// from its own origin. Sent with `setConfig` (`linkBase`); the host also
/// rewrites any loopback link it is handed (`officePublicLink`).
const String kOfficeLinkBase = String.fromEnvironment(
  'OFFICE_LINK_BASE',
  defaultValue: 'https://office.chuk.chat',
);

/// The loopback port the bundle server tries first. A fixed port keeps the
/// page origin (`http://127.0.0.1:<port>`) the same from one start to the
/// next, so the web app's IndexedDB (offline copies, its own index) stays.
/// When the port is taken, the server takes a random one (docs/OFFICE.md,
/// "Origin").
const int kOfficePreferredPort = 47180;

/// The asset folder that holds the built web bundle.
const String kOfficeAssetRoot = 'assets/office/';

/// Label of the sidebar entry and the fallback title of the screen.
String officeEntryLabel(BuildContext context) {
  final Locale? locale = Localizations.maybeLocaleOf(context);
  return locale?.languageCode == 'de' ? 'Dokumente' : 'Documents';
}
