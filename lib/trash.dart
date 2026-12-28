// Moving files to the Trash (the Recycle Bin on Windows) and back out again.

import 'dart:io';

import 'package:path/path.dart' as p;

/// The system's Trash. Tests swap in their own (see LibraryStore.trash).
class SystemTrash {
  const SystemTrash();

  /// Whether files can come back out. On Android there's no Trash: they're deleted for good.
  bool get canRestore => Platform.isMacOS || Platform.isWindows;

  /// Moves the file or folder at [path] to the Trash. Returns where it is now, when the system says.
  Future<String?> move(String path) async {
    if (Platform.isWindows) {
      // The Recycle Bin, through the same call File Explorer's Delete uses.
      await _powershell(_recycleScript, path);
      return null;
    }
    if (Platform.isMacOS) {
      // Ask macOS itself for a Trash move (with Put Back), without going through
      // Finder, which needs an extra permission and can be slow to answer.
      final r = await Process.run('osascript', ['-l', 'JavaScript', '-e', _trashScript, path]);
      if (r.exitCode != 0) throw Exception(r.stderr);
      final at = (r.stdout as String).replaceFirst(RegExp(r'\r?\n$'), '');
      return at.isEmpty ? null : at;
    }
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await Directory(path).delete(recursive: true);
    } else {
      await File(path).delete();
    }
    return null;
  }

  /// Puts what was at [path] back there. [trashed] is what [move] returned. Throws when it's no longer in the
  /// Trash, or when something else has taken its place.
  Future<void> restore(String path, String? trashed) async {
    if (FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.notFound) {
      throw FileSystemException('Something else is there now', path);
    }
    if (Platform.isWindows) {
      await _powershell(_restoreScript, path);
      return;
    }
    if (trashed == null) throw FileSystemException('Not in the Trash', path);
    await Directory(p.dirname(path)).create(recursive: true);
    if (await FileSystemEntity.isDirectory(trashed)) {
      await Directory(trashed).rename(path);
    } else {
      await File(trashed).rename(path);
    }
  }

  // The path goes in as an environment variable so no quoting can break it.
  static Future<void> _powershell(String script, String path) async {
    final r = await Process.run(
      'powershell.exe',
      ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', script],
      environment: {'LEMON_TRASH': path},
    );
    if (r.exitCode != 0) throw Exception(r.stderr);
  }

  static const _recycleScript = r'''
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName Microsoft.VisualBasic
$p = $env:LEMON_TRASH
if (Test-Path -LiteralPath $p -PathType Container) {
  [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($p, 'OnlyErrorDialogs', 'SendToRecycleBin')
} else {
  [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($p, 'OnlyErrorDialogs', 'SendToRecycleBin')
}''';

  // Each thing in the Recycle Bin is a pair of files: $R… is the thing itself and $I… says where it came from
  // (version, size, when, then the path; since Windows 10 the path has its length in front).
  static const _restoreScript = r'''
$ErrorActionPreference = 'Stop'
$p = $env:LEMON_TRASH
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$bin = Join-Path ([IO.Path]::GetPathRoot($p)) ('$Recycle.Bin\' + $sid)
$best = $null
$when = -1
foreach ($i in [IO.Directory]::GetFiles($bin, '$I*')) {
  try { $b = [IO.File]::ReadAllBytes($i) } catch { continue }
  if ($b.Length -lt 28) { continue }
  $at = 24
  if ([BitConverter]::ToInt64($b, 0) -ge 2) { $at = 28 }
  $from = [Text.Encoding]::Unicode.GetString($b, $at, $b.Length - $at).Split([char]0)[0]
  $t = [BitConverter]::ToInt64($b, 16)
  if ($from -eq $p -and $t -gt $when) { $best = $i; $when = $t }
}
if ($null -eq $best) { throw 'Not in the Recycle Bin' }
$name = [IO.Path]::GetFileName($best)
$r = Join-Path $bin ('$R' + $name.Substring(2))
[void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($p))
if ([IO.Directory]::Exists($r)) { [IO.Directory]::Move($r, $p) } else { [IO.File]::Move($r, $p) }
[IO.File]::Delete($best)''';

  static const _trashScript = r"""
function run(argv) {
  ObjC.import('Foundation');
  // $() rather than Ref(): with Ref(), osascript crashes after the move, before it can say where the file went.
  const err = $(), out = $();
  const ok = $.NSFileManager.defaultManager.trashItemAtURLResultingItemURLError($.NSURL.fileURLWithPath(argv[0]), out, err);
  if (!ok) throw new Error(ObjC.unwrap(err.localizedDescription) || 'Could not move to the Trash');
  return ObjC.unwrap(out.path);
}""";
}
