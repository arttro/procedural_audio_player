import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import 'app_settings.dart';
import 'audio_layer.dart';

// A `.prcdrlaudio` pack is a ZIP archive containing a `manifest.json`, the
// layers' audio files under `layers/<idx>_<name>/`, and an optional cover
// image. This file handles writing (exportPack) and reading (importPack) that
// format. See docs/TECHNICAL.md §6 for the on-disk layout.

/// One layer parsed from a pack: its name, volume, and absolute paths to the
/// already-extracted audio files.
class PackedLayer {
  final String name;
  final double volume;
  final List<String> filePaths;
  const PackedLayer({
    required this.name,
    required this.volume,
    required this.filePaths,
  });
}

class PackImportResult {
  final List<PackedLayer> layers;
  final Map<String, dynamic>? settings;
  final String? coverImagePath;
  const PackImportResult({
    required this.layers,
    this.settings,
    this.coverImagePath,
  });
}

// Remove characters that are illegal in Windows file/folder names.
String _sanitize(String name) =>
    name.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_').trim();

/// Writes [layers], [settings] and an optional [coverImagePath] to a
/// `.prcdrlaudio` ZIP at [destPath].
///
/// Audio file names are sanitized and prefixed with zero-padded indices
/// (`000_`, `001_`, …) so order is preserved and names can't collide.
Future<void> exportPack({
  required String destPath,
  required List<AudioLayer> layers,
  required AppSettings settings,
  String? coverImagePath,
}) async {
  final archive = Archive();

  // Build archive paths and layer manifest entries in one pass.
  final layersJson = <Map<String, dynamic>>[];
  for (int li = 0; li < layers.length; li++) {
    final layer = layers[li];
    final dir = '${li.toString().padLeft(2, '0')}_${_sanitize(layer.name)}';
    final archivePaths = <String>[];
    for (int fi = 0; fi < layer.filePaths.length; fi++) {
      final src = layer.filePaths[fi];
      final base = _sanitize(p.basenameWithoutExtension(src));
      final ext = p.extension(src);
      archivePaths.add('layers/$dir/${fi.toString().padLeft(3, '0')}_$base$ext');
    }
    layersJson.add({
      'name': layer.name,
      'volume': layer.volume,
      'files': archivePaths,
    });
  }

  final coverArchiveName =
      coverImagePath != null ? 'cover${p.extension(coverImagePath)}' : null;

  // Manifest
  final manifest = <String, dynamic>{
    'version': 1,
    'layers': layersJson,
    'settings': settings.toJson(),
  };
  if (coverArchiveName != null) manifest['coverFile'] = coverArchiveName;
  final manifestBytes = utf8.encode(jsonEncode(manifest));
  archive.addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes));

  // Cover image
  if (coverImagePath != null && coverArchiveName != null) {
    final f = File(coverImagePath);
    if (await f.exists()) {
      final bytes = await f.readAsBytes();
      archive.addFile(ArchiveFile(coverArchiveName, bytes.length, bytes));
    }
  }

  // Audio files
  for (int li = 0; li < layers.length; li++) {
    final layer = layers[li];
    final dir = '${li.toString().padLeft(2, '0')}_${_sanitize(layer.name)}';
    for (int fi = 0; fi < layer.filePaths.length; fi++) {
      final src = layer.filePaths[fi];
      final f = File(src);
      if (!await f.exists()) continue;
      final base = _sanitize(p.basenameWithoutExtension(src));
      final ext = p.extension(src);
      final archiveName = 'layers/$dir/${fi.toString().padLeft(3, '0')}_$base$ext';
      final bytes = await f.readAsBytes();
      archive.addFile(ArchiveFile(archiveName, bytes.length, bytes));
    }
  }

  final zipBytes = ZipEncoder().encode(archive);
  if (zipBytes == null) throw Exception('ZIP encoding failed');
  await File(destPath).writeAsBytes(zipBytes);
}

/// Reads the pack at [srcPath], extracts its contents into [extractDir], and
/// returns the parsed layers, settings and cover path (with absolute, on-disk
/// file paths). Throws if [srcPath] is not a valid pack (no `manifest.json`).
Future<PackImportResult> importPack({
  required String srcPath,
  required String extractDir,
}) async {
  final zipBytes = await File(srcPath).readAsBytes();
  final archive = ZipDecoder().decodeBytes(zipBytes);

  // Find manifest
  ArchiveFile? manifestEntry;
  for (final file in archive.files) {
    if (file.name == 'manifest.json') {
      manifestEntry = file;
      break;
    }
  }
  if (manifestEntry == null) {
    throw Exception('Not a valid .prcdrlaudio file: manifest.json missing');
  }
  final manifest =
      jsonDecode(utf8.decode(manifestEntry.content as List<int>))
          as Map<String, dynamic>;

  // Extract every file; archive paths use '/' as separator.
  for (final entry in archive.files) {
    if (!entry.isFile) continue;
    final outPath = p.joinAll([extractDir, ...entry.name.split('/')]);
    await Directory(p.dirname(outPath)).create(recursive: true);
    await File(outPath).writeAsBytes(entry.content as List<int>);
  }

  // Parse layer list
  final layersJson = manifest['layers'] as List<dynamic>;
  final layers = layersJson.map((lj) {
    final name = lj['name'] as String;
    final volume = (lj['volume'] as num).toDouble();
    final filePaths = (lj['files'] as List<dynamic>)
        .cast<String>()
        .map((ap) => p.joinAll([extractDir, ...ap.split('/')]))
        .toList();
    return PackedLayer(name: name, volume: volume, filePaths: filePaths);
  }).toList();

  // Optional cover image
  String? coverImagePath;
  final coverFile = manifest['coverFile'] as String?;
  if (coverFile != null) {
    final cp = p.joinAll([extractDir, ...coverFile.split('/')]);
    if (File(cp).existsSync()) coverImagePath = cp;
  }

  return PackImportResult(
    layers: layers,
    settings: manifest['settings'] as Map<String, dynamic>?,
    coverImagePath: coverImagePath,
  );
}
