// lib/features/settings/widgets/settings_search_bar.dart
//
// The settings search bar is the app's one search field. It lives in the
// component library; this file keeps the old names for the settings pages.

import 'package:chuk_chat/shared/components/app_search_field.dart';

export 'package:chuk_chat/shared/components/app_search_field.dart'
    show PinnedSettingsSearchBar, kSettingsSearchBarHeight;

typedef SettingsSearchBar = AppSearchField;
