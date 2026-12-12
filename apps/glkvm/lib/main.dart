import 'package:material_ui/material_ui.dart';

import 'src/connect_page.dart';
import 'src/session/session_controller.dart';
import 'src/session/webrtc_video_peer.dart';

void main() {
  configurePeerFactory(WebRtcVideoPeer.new);
  runApp(const GlkvmApp());
}

class GlkvmApp extends StatelessWidget {
  const GlkvmApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF4C8DFF),
      brightness: Brightness.dark,
    );
    return MaterialApp(
      title: 'GLKVM',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: scheme,
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFF101215),
      ),
      home: const ConnectPage(),
    );
  }
}
