// Nexconn answers 20604 ("sending too frequently") when a reply lands in the same second as other messages in a deal
// (the incoming message, Claire's private tip, an auto-reply). It clears within a second or two, so a send that
// gets it is retried after a short pause instead of showing "Not sent". Same rule as web/src/chat/engine.ts.
import 'chat_engine.dart' show ChatException;

const int sendTooFast = 20604;

/// Runs [send]; on [sendTooFast] waits each of [delays] in turn and tries again. Other errors are thrown at once.
Future<T> retryWhenTooFast<T>(Future<T> Function() send, {List<Duration> delays = const [Duration(seconds: 1), Duration(seconds: 2)]}) async {
  for (var i = 0;; i++) {
    try {
      return await send();
    } on ChatException catch (e) {
      if (e.code != sendTooFast || i >= delays.length) rethrow;
      await Future<void>.delayed(delays[i]);
    }
  }
}
