/// The app's component library: the one place to import chrome from.
///
/// Every screen draws its header, close and overlay targets from these
/// widgets, so a button looks the same on every page (docs/DESIGN.md, §6).
///
/// - [FloatingHeaderButton]: the round chip. 42 px opaque circle in the
///   chrome fill, 22 px glyph, 48 px press. Back, close, header actions,
///   targets over an image, a map, a video or a canvas. Variants `accent`,
///   `parked`, `busy`, disabled (`onPressed: null`).
/// - [FloatingAppBar]: the settings-style header (back chip + title pill).
/// - [ExpressiveScreen]: the frame of a full-screen viewer; same chips, same
///   pill.
/// - [FloatingChromeSurface]: the opaque fill behind the chips, the title pill
///   and any floating label (a model name over an image).
/// - [AccentIconButton]: the accent-filled round "new chat" button.
/// - [ExpressiveIconButton]: the squircle target for content inside a page
///   body (a card action, a row action). Not for headers or overlays.
/// - [PageHeaderBackdrop], [pageHeaderTitleStyle]: the frosted material
///   behind every page header, and the one title style.
/// - [StateSurface], [listItemRadius], [listItemStateLayer]: the one
///   interactive list item. Rest, hover, focus, press and selection paint in
///   one shape.
/// - [showAppSheet], [AppSheetFrame]: the one bottom sheet, and the centred
///   dialog the same content is on a wide window.
/// - [AppSearchField]: the one search field. [PinnedSettingsSearchBar] is the
///   same field under a page header.
/// - [AppPickerRow]: one choice in a picker. `showSearchablePicker` puts the
///   three together.
/// - [SidebarFrame]: the desktop sidebar's open and close (fade + content
///   glide), shared by the Chats and the Agents halves.
library;

export 'package:chuk_chat/shared/expressive/expressive_screen.dart';
export 'package:chuk_chat/shared/components/app_picker_row.dart';
export 'package:chuk_chat/shared/components/app_search_field.dart';
export 'package:chuk_chat/shared/components/app_sheet.dart';
export 'package:chuk_chat/shared/components/page_header.dart';
export 'package:chuk_chat/shared/components/sidebar_frame.dart';
export 'package:chuk_chat/shared/components/state_surface.dart';
export 'package:chuk_chat/shared/expressive/motion.dart'
    show ExpressiveIconButton;
export 'package:chuk_chat/shared/widgets/accent_icon_button.dart';
export 'package:chuk_chat/shared/layout/floating_app_bar.dart';
export 'package:chuk_chat/shared/layout/floating_chrome_surface.dart';
