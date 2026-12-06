// Pairing screen tests for the Hermes flow (stage 2): gateway host/port
// entry prefilled with the default gateway, pairing-step mapping, and the
// screen rendering its gateway form + instructions.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_companion/app/chat.dart';
import 'package:hermes_companion/app/model.dart';
import 'package:hermes_companion/app/storage.dart';
import 'package:hermes_companion/src/gadget/service.dart';
import 'package:hermes_companion/ui/pairing_screen.dart';
import 'package:hermes_companion/ui/scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('pairingStepIndex', () {
    test('disconnected starts at the gateway step', () {
      expect(
        pairingStepIndex(HermesConnectionState.disconnected, paired: false),
        0,
      );
    });

    test('connecting and handshaking advance to the connecting step', () {
      expect(
        pairingStepIndex(HermesConnectionState.connecting, paired: false),
        1,
      );
      expect(
        pairingStepIndex(HermesConnectionState.handshaking, paired: false),
        1,
      );
    });

    test('pairing state shows the code step', () {
      expect(
        pairingStepIndex(HermesConnectionState.pairing, paired: false),
        2,
      );
    });

    test('connected or paired reaches the final step', () {
      expect(
        pairingStepIndex(HermesConnectionState.connected, paired: false),
        3,
      );
      expect(
        pairingStepIndex(HermesConnectionState.disconnected, paired: true),
        3,
      );
    });
  });

  group('PairingScreen', () {
    Future<void> pumpScreen(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsStore.init();
      final presentation =
          PresentationState(settings: settings.loadSettings());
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
      await tester.pumpWidget(
        AppScope(
          service: service,
          presentation: presentation,
          settings: settings,
          chat: chat,
          child: const MaterialApp(home: PairingScreen()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows the gateway form prefilled with the default gateway',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'hermes_gateway_host': '100.68.208.113',
        'hermes_gateway_port': 8765,
      });
      final settings = await SettingsStore.init();
      final presentation =
          PresentationState(settings: settings.loadSettings());
      final service = GadgetService(
        commands: const {},
        runCommand: (_, _, _) async => {'ok': true},
        version: '0.1.0',
        credentialStore: MemoryHermesCredentialStore(),
      );
      final chat = ChatHistory();
      addTearDown(() async {
        await service.stop();
        chat.close();
        presentation.close();
      });
      await tester.pumpWidget(
        AppScope(
          service: service,
          presentation: presentation,
          settings: settings,
          chat: chat,
          child: const MaterialApp(home: PairingScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Pair with Hermes'), findsOneWidget);
      expect(find.text('100.68.208.113'), findsOneWidget);
      expect(find.text('8765'), findsOneWidget);
      expect(find.text('Connect'), findsOneWidget);
      expect(find.text('How pairing works'), findsOneWidget);
    });

    testWidgets('renders with a plain service scope', (tester) async {
      await pumpScreen(tester);
      expect(find.text('Pair with Hermes'), findsOneWidget);
      expect(find.text('Hermes gateway'), findsOneWidget);
    });
  });
}
