import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// File extension this app owns.
const String packExtension = '.prcdrlaudio';

/// Programmatic identifier used under HKCU\Software\Classes.
const String _progId = 'ProceduralAudioPlayer.Pack';
const String _friendlyName = 'Procedural Audio Pack';

/// Returns the first launch argument that points to an existing
/// `.prcdrlaudio` file, or `null` if none was passed.
///
/// When a user double-clicks an associated file, or drags one onto the
/// `.exe`, Windows launches us with the file path as a command-line
/// argument — which the Windows runner forwards to Dart's `main(args)`.
String? packPathFromArgs(List<String> args) {
  for (final a in args) {
    if (a.toLowerCase().endsWith(packExtension) && File(a).existsSync()) {
      return a;
    }
  }
  return null;
}

/// Registers the `.prcdrlaudio` file type with Windows so that
/// double-clicking a pack opens it in this app.
///
/// Writes to `HKCU\Software\Classes`, which is per-user and needs no admin
/// rights. The work runs at most once per executable location: a marker
/// file records the path we registered for, so normal launches do nothing.
Future<void> ensureFileAssociation() async {
  if (!Platform.isWindows) return;
  try {
    final exe = Platform.resolvedExecutable;
    final marker = await _markerFile();
    if (await marker.exists() &&
        (await marker.readAsString()).trim() == exe) {
      return; // Already registered for this exe location.
    }
    await _register(exe);
    await marker.parent.create(recursive: true);
    await marker.writeAsString(exe);
  } catch (_) {
    // Best-effort — the app is still fully usable via the in-app importer.
  }
}

Future<File> _markerFile() async {
  final dir = await getApplicationSupportDirectory();
  return File(p.join(dir.path, 'file_association.marker'));
}

Future<void> _register(String exe) async {
  const classes = r'HKCU\Software\Classes';
  // .prcdrlaudio -> ProgId
  await _reg(['add', '$classes\\$packExtension', '/ve', '/d', _progId, '/f']);
  // ProgId friendly name (shown in Explorer's "Type" column)
  await _reg(['add', '$classes\\$_progId', '/ve', '/d', _friendlyName, '/f']);
  // Icon: use the app executable's embedded icon.
  await _reg([
    'add', '$classes\\$_progId\\DefaultIcon', '/ve', '/d', '$exe,0', '/f',
  ]);
  // Open command: launch the app, passing the clicked file as an argument.
  await _reg([
    'add', '$classes\\$_progId\\shell\\open\\command',
    '/ve', '/d', '"$exe" "%1"', '/f',
  ]);
}

Future<void> _reg(List<String> args) async {
  await Process.run('reg', args, runInShell: false);
}
