// Live call tests on a simulator or device (local dev server + Nexconn), with the web call layer running inside the
// app's WebView exactly as in the app. Lakshmi is on the web app (scripts/call-answer.mjs); each call must ring,
// connect and end. Run one test at a time with its web side:
//   phone → web:  node scripts/call-answer.mjs --hangup-after=5 &
//                 flutter test integration_test/call_live_test.dart --plain-name "phone → web" -d <device> $DEFINES
//   web → phone:  node scripts/call-answer.mjs --dial=audio --dial-after=40 --hangup-after=5 &
//                 flutter test integration_test/call_live_test.dart --plain-name "web → phone" -d <device> $DEFINES
//   DEFINES="--dart-define=API_BASE=http://localhost:8787 --dart-define=WEB_BASE=http://localhost:5173"
// `flutter test` reinstalls the app, which resets the microphone grant, and nobody is there to tap Allow. Grant it
// while the test starts:
//   iOS:     xcrun simctl privacy booted grant microphone ai.claireconnect.claireConnect   (before the run)
//   Android: for i in $(seq 60); do adb shell pm grant ai.claireconnect.claire_connect android.permission.RECORD_AUDIO; sleep 2; done &
import 'package:claire_connect/api/api_client.dart';
import 'package:claire_connect/api/json.dart';
import 'package:claire_connect/call/call_bridge.dart';
import 'package:claire_connect/call/call_layer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

const amit = '9000000001';
const conversation = 'deal_NQTZ0uftTJOD'; // Amit ↔ Lakshmi

/// Pumps until [done] or [seconds] pass; returns whether [done] became true.
Future<bool> waitFor(WidgetTester tester, bool Function() done, {int seconds = 30}) async {
  for (var i = 0; i < seconds * 4 && !done(); i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
  return done();
}

/// Amit signed in, with the call layer on screen and connected; [phases] records every call phase change.
Future<({CallBridge bridge, List<String> phases, Map<String, dynamic> detail})> signedInCallLayer(WidgetTester tester) async {
  final api = ApiClient();
  final token = asStr(asMap(await api.post('/api/auth/verify', {'phone': amit, 'otp': '123456'}))['token']);
  api.token = token;
  final detail = asMap(await api.get('/api/conversations/$conversation'));
  final bridge = CallBridge();
  final phases = <String>[];
  bridge.addListener(() {
    if (phases.isEmpty || phases.last != bridge.phase) phases.add(bridge.phase);
  });
  await tester.pumpWidget(MaterialApp(home: CallLayer(bridge: bridge, child: const Scaffold(body: Center(child: Text('call test'))))));
  bridge.signIn(token);
  expect(await waitFor(tester, () => bridge.chatState == 'connected', seconds: 60), isTrue, reason: 'the call page connects to Nexconn (chat state ${bridge.chatState})');
  await tester.pump(const Duration(seconds: 2));
  return (bridge: bridge, phases: phases, detail: detail);
}

/// The call ends (Lakshmi hangs up after a few seconds; otherwise hang up from here) and the call screen closes.
Future<void> expectEnds(WidgetTester tester, CallBridge bridge, List<String> phases) async {
  if (!await waitFor(tester, () => bridge.phase == 'idle' || bridge.phase == 'ended', seconds: 20)) await bridge.hangUp();
  expect(await waitFor(tester, () => bridge.phase == 'idle', seconds: 20), isTrue, reason: 'the call screen closes (phases: $phases)');
  debugPrint('CALL phases: ${phases.join(' → ')}');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('phone → web voice call rings, connects and ends', (tester) async {
    final (:bridge, :phases, :detail) = await signedInCallLayer(tester);
    final c = asMap(detail['conversation']);
    final cp = asMap(detail['counterpart']);
    final peer = CallPeer(userId: asStr(asList(cp['userIds']).first), name: asStr(cp['name']));
    await bridge.call(peer, 'audio', channelId: asStrOrNull(c['channelId']) ?? asStrOrNull(c['channel_id']), conversationId: conversation);

    expect(await waitFor(tester, () => bridge.phase == 'active', seconds: 60), isTrue, reason: 'the call connects (phases: $phases)');
    await expectEnds(tester, bridge, phases);
    expect(phases, containsAllInOrder(['outgoing', 'active']));
  });

  testWidgets('web → phone voice call rings on the phone, is answered there and ends', (tester) async {
    final (:bridge, :phases, detail: _) = await signedInCallLayer(tester);
    expect(await waitFor(tester, () => bridge.phase == 'incoming', seconds: 120), isTrue, reason: 'the call rings on the phone (phases: $phases)');
    await tester.pump(const Duration(seconds: 1));
    // Answer on the web call screen inside the WebView, as a tap on its Accept button would.
    await bridge.controller!.runJavaScript("document.querySelector('[data-call-action=\"accept\"]').click()");
    expect(await waitFor(tester, () => bridge.phase == 'active', seconds: 30), isTrue, reason: 'the call connects (phases: $phases)');
    await expectEnds(tester, bridge, phases);
    expect(phases, containsAllInOrder(['incoming', 'active']));
  });
}
