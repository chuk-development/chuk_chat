import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

enum AppId { docs, sheets, slides }

enum StartOverlay { none, share, history }

class AppInfo {
  const AppInfo({
    required this.id,
    required this.label,
    required this.icon,
    required this.accent,
    required this.docName,
    required this.ext,
    required this.tabs,
  });

  final AppId id;

  /// Label in the app tile dropdown.
  final String label;
  final IconData icon;

  /// Type accent (DESIGN.md, "Type accents").
  final Color accent;
  final String docName;
  final String ext;
  final List<String> tabs;
}

const apps = {
  AppId.docs: AppInfo(
    id: AppId.docs,
    label: 'Dokument',
    icon: LucideIcons.fileText,
    accent: Color(0xFF2563EB),
    docName: 'Angebot Q1 2027',
    ext: '.docx',
    tabs: [
      'Datei',
      'Start',
      'Einfügen',
      'Entwurf',
      'Layout',
      'Referenzen',
      'Überprüfen',
      'Ansicht',
      'KI',
    ],
  ),
  AppId.sheets: AppInfo(
    id: AppId.sheets,
    label: 'Tabelle',
    icon: LucideIcons.sheet,
    accent: Color(0xFF16A34A),
    docName: 'Budget 2027',
    ext: '.xlsx',
    tabs: [
      'Datei',
      'Start',
      'Einfügen',
      'Seitenlayout',
      'Formeln',
      'Daten',
      'Überprüfen',
      'Ansicht',
      'KI',
    ],
  ),
  AppId.slides: AppInfo(
    id: AppId.slides,
    label: 'Präsentation',
    icon: LucideIcons.presentation,
    accent: Color(0xFFEA580C),
    docName: 'Roadmap 2027',
    ext: '.pptx',
    tabs: [
      'Datei',
      'Start',
      'Einfügen',
      'Entwurf',
      'Übergänge',
      'Animationen',
      'Bildschirmpräsentation',
      'Überprüfen',
      'Ansicht',
      'KI',
    ],
  ),
};

/// Deep links: --dart-define=APP=docs|sheets|slides OVERLAY=none|share|history THEME=light|dark
class StartState {
  static const _app = String.fromEnvironment('APP', defaultValue: 'docs');
  static const _overlay = String.fromEnvironment(
    'OVERLAY',
    defaultValue: 'none',
  );
  static const _theme = String.fromEnvironment('THEME', defaultValue: 'light');

  static AppId get app =>
      AppId.values.firstWhere((a) => a.name == _app, orElse: () => AppId.docs);
  static StartOverlay get overlay => StartOverlay.values.firstWhere(
    (o) => o.name == _overlay,
    orElse: () => StartOverlay.none,
  );
  static bool get dark => _theme == 'dark';
}
