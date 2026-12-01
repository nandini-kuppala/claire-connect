// A send Nexconn rejects as too frequent (20604) is retried; other errors are not.
import 'package:claire_connect/chat/chat_engine.dart' show ChatException;
import 'package:claire_connect/chat/send_retry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const fast = [Duration.zero, Duration.zero];

  test('20604 is retried until the send goes through', () async {
    var calls = 0;
    final r = await retryWhenTooFast(() async {
      if (++calls < 3) throw ChatException(sendTooFast);
      return 'sent';
    }, delays: fast);
    expect(r, 'sent');
    expect(calls, 3);
  });

  test('gives up after the last pause and surfaces 20604', () async {
    var calls = 0;
    await expectLater(retryWhenTooFast<String>(() async {
      calls++;
      throw ChatException(sendTooFast);
    }, delays: fast), throwsA(isA<ChatException>().having((e) => e.code, 'code', sendTooFast)));
    expect(calls, 3);
  });

  test('other errors are thrown at once', () async {
    var calls = 0;
    await expectLater(retryWhenTooFast<String>(() async {
      calls++;
      throw ChatException(22406);
    }, delays: fast), throwsA(isA<ChatException>()));
    expect(calls, 1);
  });
}
