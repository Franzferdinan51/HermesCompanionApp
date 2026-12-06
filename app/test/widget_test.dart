// Smoke test for the home tabs: with a stubbed service scope the
// home screen renders the placeholder, the unpaired state and the
// settings affordance, and settings navigates.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_companion/app/chat.dart';
import 'package:hermes_companion/app/model.dart';
import 'package:hermes_companion/src/gadget/service.dart';
import 'package:hermes_companion/ui/home_tabs.dart';
import 'package:hermes_companion/ui/scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hermes_companion/app/storage.dart';

void main() {
  testWidgets('companion screen renders unpaired placeholder',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.init();
    final presentation = PresentationState(settings: settings.loadSettings());
    final service = GadgetService(
      commands: const {},
      runCommand: (_, _, _) async => {'ok': true},
      version: '0.1.0',
      credentialStore: MemoryHermesCredentialStore(),
      host: '127.0.0.1',
      port: 1,
    );
    final chat = ChatHistory();
    addTearDown(() async {
      await service.stop();
      chat.close();
      presentation.close();
    });
    // Not started: the service's initial state is unpaired, which is
    // what the screen renders. (Starting the Hermes client here would
    // spin a real WebSocket reconnect loop inside the fake-async zone.)

    await tester.pumpWidget(AppScope(
      service: service,
      presentation: presentation,
      settings: settings,
      chat: chat,
      child: const MaterialApp(
        home: HomeTabs(),
      ),
    ));
    await tester.pump();
    for (var i = 0;
        i < 20 && find.text('Not paired').evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('Hermes'), findsOneWidget);
    expect(find.text('Waiting for character'), findsOneWidget);
    expect(find.text('Not paired'), findsOneWidget);

    // Settings lives in the nav drawer now: open it and tap the row.
    await tester.tap(find.byTooltip('Menu'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.tap(find.byKey(const ValueKey('drawer_Settings')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('Companion Settings'), findsOneWidget);

    // Stop the service inside the body: the binding verifies no timers
    // are pending before addTearDown callbacks run. The tearDown above
    // stays as the failure-path net (all stops are idempotent).
    // Unmount before returning so the character ticker is disposed.
    await service.stop();
    chat.close();
    presentation.close();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
