import 'package:flutter/material.dart';
import 'app_settings.dart';
import 'app_theme.dart';
import 'file_association.dart';
import 'home_page.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();

  // If launched by double-clicking a .prcdrlaudio file (or dragging one onto
  // the .exe), Windows passes the file path as a command-line argument.
  final initialPackPath = packPathFromArgs(args);

  // Make sure double-click opens this app next time (per-user, no admin).
  ensureFileAssociation();

  runApp(ProceduralPlayerApp(initialPackPath: initialPackPath));
}

class ProceduralPlayerApp extends StatefulWidget {
  final String? initialPackPath;
  const ProceduralPlayerApp({super.key, this.initialPackPath});

  @override
  State<ProceduralPlayerApp> createState() => _ProceduralPlayerAppState();
}

class _ProceduralPlayerAppState extends State<ProceduralPlayerApp> {
  final _settings = AppSettings();

  @override
  void initState() {
    super.initState();
    _settings.addListener(_onSettings);
  }

  void _onSettings() => setState(() {});

  @override
  void dispose() {
    _settings.removeListener(_onSettings);
    _settings.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Procedural Player',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(_settings.theme),
      home: HomePage(
        settings: _settings,
        initialPackPath: widget.initialPackPath,
      ),
    );
  }
}
