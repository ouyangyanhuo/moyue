import 'package:flutter/material.dart';

/// Flutter exposes title and content padding on AlertDialog itself.
AlertDialog moyueAlertDialog({
  Widget? icon,
  Widget? title,
  required Widget content,
  required List<Widget> actions,
  MainAxisAlignment? actionsAlignment,
  bool scrollable = false,
}) => AlertDialog(
  icon: icon,
  iconPadding: EdgeInsets.fromLTRB(20, 24, 20, title == null ? 0 : 16),
  title: title,
  titlePadding: EdgeInsets.fromLTRB(20, icon == null ? 24 : 0, 20, 0),
  content: content,
  contentPadding: EdgeInsets.fromLTRB(20, title == null ? 16 : 10, 20, 24),
  actions: actions,
  actionsAlignment: actionsAlignment,
  scrollable: scrollable,
);
