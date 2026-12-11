//import 'package:material_ui/material_ui.dart';
import 'package:flutter/widgets.dart'; // Even lighter than material.dart!

/// Global navigator key used for lazy dialog context resolution.
final GlobalKey<NavigatorState> materialNavigatorKey = GlobalKey<NavigatorState>();

/// Lazily fetches the active [BuildContext] from the global navigator key.
BuildContext? getGlobalContext() => materialNavigatorKey.currentContext;
