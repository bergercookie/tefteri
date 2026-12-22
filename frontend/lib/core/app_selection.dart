/// Makes the text of the whole app selectable.
library;

import 'package:flutter/material.dart';

/// Wraps [child] (the app's navigator) in one [SelectionArea].
///
/// A selection area needs an [Overlay] above it for the selection handles and
/// the copy menu, and the navigator is not above `MaterialApp.builder`. This
/// widget therefore brings its own overlay. Dialogs, menus and messages sit in
/// the navigator below, so their text can be selected too.
///
/// Draggable widgets exclude their own text with `SelectionContainer.disabled`,
/// because a drag on them moves the item.
class AppSelection extends StatefulWidget {
  /// Creates the wrapper.
  const AppSelection({required this.child, super.key});

  /// The navigator of the app.
  final Widget child;

  @override
  State<AppSelection> createState() => _AppSelectionState();
}

class _AppSelectionState extends State<AppSelection> {
  late final OverlayEntry _entry =
      OverlayEntry(builder: (_) => SelectionArea(child: widget.child));

  @override
  void didUpdateWidget(AppSelection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.child != widget.child) _entry.markNeedsBuild();
  }

  @override
  void dispose() {
    _entry.remove();
    _entry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}

/// Like [showDialog], with the text selection of the app switched off inside
/// the dialog.
///
/// A dialog that opens, closes and opens again while the mouse selects text
/// under it can make Flutter's selection code fail with "Null check operator
/// used on a null value", and the page turns gray. The text of a dialog is
/// not worth that risk, so use this and not [showDialog] in the app.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useSafeArea = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  Offset? anchorPoint,
}) =>
    showDialog<T>(
      context: context,
      builder: (context) =>
          SelectionContainer.disabled(child: builder(context)),
      barrierDismissible: barrierDismissible,
      barrierColor: barrierColor,
      barrierLabel: barrierLabel,
      useSafeArea: useSafeArea,
      useRootNavigator: useRootNavigator,
      routeSettings: routeSettings,
      anchorPoint: anchorPoint,
    );
