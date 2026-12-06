import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_companion/src/gadget/hermes/hermes.dart';

void main() {
  test('parses challenge, enrolled and not', () {
    final fresh =
        parseHermesMessage({
              'type': 'challenge',
              'nonce': 'n1',
              'enrolled': false,
            })
            as HermesChallengeMessage;
    expect(fresh.nonce, 'n1');
    expect(fresh.enrolled, isFalse);

    final known =
        parseHermesMessage({
              'type': 'challenge',
              'nonce': 'n2',
              'enrolled': true,
            })
            as HermesChallengeMessage;
    expect(known.enrolled, isTrue);
  });

  test('parses welcome with session, pairing and heartbeat', () {
    final m =
        parseHermesMessage({
              'type': 'welcome',
              'session': 's-1',
              'paired': false,
              'heartbeat_s': 15,
              'server': 'hermes',
              'proto': 1,
            })
            as HermesWelcomeMessage;
    expect(m.session, 's-1');
    expect(m.paired, isFalse);
    expect(m.heartbeatSeconds, 15);
  });

  test('parses pairing, paired and unpaired (with reason)', () {
    final pairing =
        parseHermesMessage({
              'type': 'pairing',
              'code': 'ABCD2345',
              'command': 'hermes pairing approve gadget ABCD2345',
            })
            as HermesPairingMessage;
    expect(pairing.code, 'ABCD2345');
    expect(pairing.command, contains('approve'));

    final paired =
        parseHermesMessage({'type': 'paired'}) as HermesPairedMessage;
    expect(paired.paired, isTrue);
    expect(paired.reason, isNull);

    final unpaired =
        parseHermesMessage({'type': 'unpaired', 'reason': 'routed'})
            as HermesPairedMessage;
    expect(unpaired.paired, isFalse);
    expect(unpaired.reason, 'routed');
  });

  test('parses the streaming chat sequence', () {
    final start = parseHermesMessage({'type': 'turn.start', 'turn': 't1'});
    expect(start, isA<HermesTurnStartMessage>());

    final delta =
        parseHermesMessage({'type': 'reply.delta', 'turn': 't1', 'text': 'hel'})
            as HermesReplyDeltaMessage;
    expect(delta.turn, 't1');
    expect(delta.text, 'hel');

    final reply =
        parseHermesMessage({
              'type': 'reply',
              'turn': 't1',
              'text': 'hello',
              'interim': true,
            })
            as HermesReplyMessage;
    expect(reply.interim, isTrue);

    final end =
        parseHermesMessage({
              'type': 'turn.end',
              'turn': 't1',
              'outcome': 'success',
            })
            as HermesTurnEndMessage;
    expect(end.outcome, 'success');
  });

  test('parses prompt (approval), choice and their closes', () {
    final prompt =
        parseHermesMessage({
              'type': 'prompt',
              'id': 'p1',
              'title': 'Allow?',
              'text': 'Run it?',
              'ttl_s': 30,
            })
            as HermesPromptMessage;
    expect(prompt.id, 'p1');
    expect(prompt.ttlSeconds, 30.0);

    final choice =
        parseHermesMessage({
              'type': 'choice',
              'id': 'c1',
              'title': 'Pick',
              'options': ['a', 'b'],
            })
            as HermesChoiceMessage;
    expect(choice.options, ['a', 'b']);

    expect(
      parseHermesMessage({'type': 'prompt.close', 'id': 'p1'}),
      isA<HermesPromptCloseMessage>(),
    );
    expect(
      parseHermesMessage({'type': 'choice.close', 'id': 'c1'}),
      isA<HermesChoiceCloseMessage>(),
    );
  });

  test('parses display cards, structured and plain', () {
    final card =
        parseHermesMessage({
              'type': 'display',
              'title': 'Card',
              'body': 'Body',
              'id': 'card-1',
              'items': ['one', 'two'],
              'progress': 40,
              'qr': 'payload',
            })
            as HermesDisplayMessage;
    expect(card.cardId, 'card-1');
    expect(card.items, ['one', 'two']);
    expect(card.progress, 40);
    expect(card.qr, 'payload');

    final plain =
        parseHermesMessage({'type': 'display', 'body': 'just text'})
            as HermesDisplayMessage;
    expect(plain.title, isNull);
    expect(plain.items, isEmpty);
  });

  test('parses action requests and error frames', () {
    final action =
        parseHermesMessage({
              'type': 'action',
              'id': 'a1',
              'name': 'buddy.notify',
              'args': {'title': 'hi'},
            })
            as HermesActionMessage;
    expect(action.name, 'buddy.notify');
    expect(action.args['title'], 'hi');

    final error =
        parseHermesMessage({
              'type': 'error',
              'code': 'auth_failed',
              'message': 'nope',
            })
            as HermesErrorMessage;
    expect(error.code, 'auth_failed');
  });

  test('parses stream markers and keeps unknown types', () {
    final stream =
        parseHermesMessage({
              'type': 'audio.start',
              'stream': 2,
              'rate': 16000,
              'turn': 't1',
            })
            as HermesStreamMessage;
    expect(stream.stream, 2);
    expect(stream.rate, 16000);

    final unknown = parseHermesMessage({'type': 'from.the.future', 'x': 1});
    expect(unknown, isA<HermesUnknownMessage>());
    expect(unknown.type, 'from.the.future');
  });

  test('decodeHermesTextFrame rejects non-JSON and non-object frames', () {
    expect(decodeHermesTextFrame('not json'), isNull);
    expect(decodeHermesTextFrame('[1,2]'), isNull);
    expect(
      decodeHermesTextFrame('{"type":"ping","ts":7}'),
      isA<HermesPingMessage>(),
    );
  });

  test('outbound builders produce the gateway routes', () {
    final hello = buildHello(
      deviceId: 'hg-630dcd2966c43366',
      name: 'Test',
      firmware: '0.1.0',
    );
    expect(hello['type'], 'hello');
    expect(hello['proto'], 1);
    expect(hello['device_id'], 'hg-630dcd2966c43366');

    expect(buildAuthKey('k'), {'type': 'auth', 'key': 'k'});
    expect(buildAuthMac('m'), {'type': 'auth', 'mac': 'm'});
    expect(buildText('t1', 'hi'), {'type': 'text', 'id': 't1', 'text': 'hi'});
    expect(buildPromptReply('p1', 'yes'), {
      'type': 'prompt.reply',
      'id': 'p1',
      'answer': 'yes',
    });
    expect(buildChoiceReply('c1', 2), {
      'type': 'choice.reply',
      'id': 'c1',
      'index': 2,
    });
    expect(buildActionResult('a1', ok: false, error: 'boom'), {
      'type': 'action.result',
      'id': 'a1',
      'ok': false,
      'error': 'boom',
    });
    expect(buildSessionNew(), {'type': 'session.new'});
    expect(buildCancel(), {'type': 'cancel'});
  });
}
