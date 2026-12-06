// Shared app context: the gadget service, presentation state and settings
// store are created once at the root and exposed to descendant widgets
// through this InheritedWidget so screens stay decoupled from
// construction order.

import 'package:flutter/material.dart';

import '../app/chat.dart';
import '../app/model.dart';
import '../app/phone_bridge.dart';
import '../app/storage.dart';
import 'package:hermes_companion/src/gadget/service.dart';

class AppScope extends InheritedWidget {
  const AppScope({
    super.key,
    required this.service,
    required this.presentation,
    required this.settings,
    required this.chat,
    this.phone = const PhoneBridge(),
    required super.child,
  });

  final GadgetService service;
  final PresentationState presentation;
  final SettingsStore settings;
  final ChatHistory chat;
  final PhoneBridge phone;

  static AppScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope missing; wrap the app in it');
    return scope!;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      service != oldWidget.service ||
      presentation != oldWidget.presentation ||
      settings != oldWidget.settings ||
      chat != oldWidget.chat ||
      phone != oldWidget.phone;
}
