import 'dart:async';

import 'package:flutter/material.dart';

import 'ui/chat_page.dart';
import 'xiaozhi/xiaozhi_client.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final navigatorKey = GlobalKey<NavigatorState>();
  final client = XiaozhiClient(navigatorKey: navigatorKey);
  // Connect in the background; the chat screen shows the live status
  // while the client starts up.
  unawaited(client.initialize());
  runApp(XiaozhiApp(client: client, navigatorKey: navigatorKey));
}

/// The app root. Material 3 with a seed color, so both the light and
/// the dark theme stay coherent and readable. No colors are hard-coded
/// in the screens — everything comes from the color scheme.
class XiaozhiApp extends StatelessWidget {
  const XiaozhiApp({
    super.key,
    required this.client,
    required this.navigatorKey,
  });

  final XiaozhiClient client;
  final GlobalKey<NavigatorState> navigatorKey;

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF5B5BD6);
    return MaterialApp(
      title: 'Xiaozhi',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: seed),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      themeMode: ThemeMode.system,
      home: ChatPage(client: client),
    );
  }
}
