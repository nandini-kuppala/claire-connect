// Screen sweep: renders the main screens with recorded API data (test/fixtures/api.json) on a small phone
// (360 × 640) in English and Tamil (long words), at normal and large text, and checks what a tester would:
//   - nothing overflows its box (a RenderFlex overflow fails the test),
//   - every tap target is at least 44 × 44 (iOS guideline) and has a label (screen readers).
// Screens that need a live Nexconn connection (chats) are covered by the device tests in docs/TESTING.md.
import 'dart:convert';
import 'dart:io';

import 'package:claire_connect/api/api_client.dart';
import 'package:claire_connect/app_services.dart';
import 'package:claire_connect/chat/chat_engine.dart';
import 'package:claire_connect/i18n/i18n.dart';
import 'package:claire_connect/screens/compare_screen.dart';
import 'package:claire_connect/screens/goods_record_screen.dart';
import 'package:claire_connect/screens/goods_screen.dart';
import 'package:claire_connect/screens/home_screen.dart';
import 'package:claire_connect/screens/language_screen.dart';
import 'package:claire_connect/screens/login_screen.dart';
import 'package:claire_connect/screens/orders_screen.dart';
import 'package:claire_connect/screens/profile_screen.dart';
import 'package:claire_connect/screens/results_screen.dart';
import 'package:claire_connect/screens/storefront_screen.dart';
import 'package:claire_connect/cards/card_payload.dart';
import 'package:claire_connect/session/session_store.dart';
import 'package:claire_connect/theme/app_theme.dart';
import 'package:claire_connect/theme/tokens.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final Map<String, dynamic> fx = jsonDecode(File('test/fixtures/api.json').readAsStringSync()) as Map<String, dynamic>;

Map<String, String> strings(String lang) => {
      for (final ns in (jsonDecode(File('assets/i18n/$lang.json').readAsStringSync()) as Map<String, dynamic>).entries)
        for (final k in (ns.value as Map<String, dynamic>).entries) '${ns.key}.${k.key}': '${k.value}',
    };

/// Answers the app's requests from the fixtures.
ApiClient fakeApi() => ApiClient(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        final p = r.url.path;
        final body = switch (p) {
          '/api/me' => fx['me'],
          '/api/requirements' => fx['requirements'],
          '/api/orders' => fx['orders'],
          '/api/demo-accounts' => fx['demo_accounts'],
          '/api/sc/home' => fx['sc_home'],
          '/api/sc/goods/out' => fx['sc_out'],
          '/api/sc/goods/coming' => fx['sc_coming'],
          '/api/sc/goods/in' => fx['sc_in'],
          _ when p.startsWith('/api/requirements/') => fx['requirement'],
          _ when p.startsWith('/api/businesses/') => fx['business'],
          _ when p.startsWith('/api/sc/movements/') => fx['sc_movement'],
          _ => <String, dynamic>{},
        };
        return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      }),
    );

Future<AppServices> signedIn(String lang) async {
  final api = fakeApi();
  final session = SessionStore(api);
  final me = Map<String, dynamic>.from(fx['me'] as Map);
  me['user'] = {...(me['user'] as Map), 'language': lang};
  await session.apply(me, newToken: 'test-token');
  return AppServices(api: api, session: session, i18n: I18n.fromTables(en: strings('en'), current: strings(lang), lang: lang), engine: ChatEngine.instance);
}

List<MatchCardData> singles() {
  final results = (fx['requirement'] as Map)['results'] as Map;
  return [...(results['singles'] as List), ...(results['mto'] as List? ?? const [])].map((j) => MatchCardData.fromJson(Map<String, dynamic>.from(j as Map))).toList();
}

final screens = <String, Widget Function()>{
  'login': () => const LoginScreen(),
  'language': () => const LanguageScreen(),
  'home': () => Scaffold(body: HomeScreen(onOpenChats: () {})), // a tab inside the shell's Scaffold
  'results': () => const ResultsScreen(requirementId: 'r_1'),
  'compare': () => CompareScreen(cards: singles(), unit: 'piece', qty: 500, requirementId: 'r_1'),
  'storefront': () => const StorefrontScreen(businessId: 'b_lakshmi'),
  'orders': () => const OrdersScreen(),
  'profile': () => const ProfileScreen(),
  'goods': () => const GoodsScreen(),
  'goods record': () => const GoodsRecordScreen(movementId: 'mv_1'),
};

/// Real fonts so text measures like on a phone (the default test font draws every glyph as a full square):
/// Roboto and Material icons from the Flutter SDK, plus a Tamil font when this machine has one.
Future<bool> loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? '';
  final material = '$root/bin/cache/artifacts/material_fonts';
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files.where((f) => File(f).existsSync())) {
      loader.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
    }
    await loader.load();
  }

  await load('Roboto', ['$material/Roboto-Regular.ttf', '$material/Roboto-Medium.ttf', '$material/Roboto-Bold.ttf']);
  await load('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
  const tamil = ['/System/Library/Fonts/Supplemental/Tamil Sangam MN.ttc', '/usr/share/fonts/truetype/noto/NotoSansTamil-Regular.ttf'];
  final tamilFont = tamil.where((f) => File(f).existsSync()).toList();
  if (tamilFont.isNotEmpty) await load('Noto Sans Tamil', tamilFont.take(1).toList());
  return tamilFont.isNotEmpty;
}

void main() {
  var hasTamilFont = false;
  setUpAll(() async => hasTamilFont = await loadFonts());
  setUp(() {
    AppFonts.useGoogleFonts = false;
    SharedPreferences.setMockInitialValues({});
  });

  for (final lang in ['en', 'ta']) {
    for (final textScale in [1.0, 1.3]) {
      for (final entry in screens.entries) {
        testWidgets('${entry.key} · $lang · text ×$textScale: fits a small phone, tap targets ≥ 44 and labelled', (tester) async {
          tester.view.physicalSize = const Size(360, 640) * 3;
          tester.view.devicePixelRatio = 3;
          addTearDown(tester.view.reset);
          final services = await signedIn(lang);
          final handle = tester.ensureSemantics();

          await tester.pumpWidget(AppScope(
            services: services,
            child: I18nScope(
              i18n: services.i18n,
              child: MaterialApp(
                theme: buildAppTheme(),
                builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)), child: child!),
                home: entry.value(),
              ),
            ),
          ));
          // Let the fake requests answer and the lists build (spinners never settle, so pump a few frames).
          for (var i = 0; i < 6; i++) {
            await tester.pump(const Duration(milliseconds: 120));
          }

          final error = tester.takeException();
          // Without a Tamil font, Tamil glyphs are drawn as squares and every row looks too wide: skip only that check.
          if (lang == 'en' || hasTamilFont) expect(error, isNull, reason: 'layout error on ${entry.key} ($lang, ×$textScale)');
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          handle.dispose();
        });
      }
    }
  }
}
