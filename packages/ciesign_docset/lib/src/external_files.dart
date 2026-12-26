import 'dart:io';

import 'package:ciesign_ades/ciesign_ades.dart';

/// Il file è un programma: aprirlo lo eseguirebbe.
class ExecutableFileException implements Exception {
  const ExecutableFileException(this.name);
  final String name;

  @override
  String toString() =>
      '"$name" è un programma o uno script: Firmami non lo apre, perché potrebbe danneggiare il dispositivo. '
      'Se sai che cos\'è e di chi è, salvane una copia.';
}

/// File interni aperti con l'app predefinita del sistema: arrivano da buste,
/// archivi e allegati preparati da altri, quindi vanno trattati come file
/// scaricati da Internet. Condiviso dalle app desktop e mobile.
class ExternalFiles {
  ExternalFiles(this.temporaryDirectory);

  final Directory temporaryDirectory;

  Directory get _root => Directory('${temporaryDirectory.path}${Platform.pathSeparator}firmami-aperti');

  /// Estensioni che Windows, macOS, Linux o Android eseguono all'apertura.
  static const _executable = {
    'exe', 'com', 'scr', 'pif', 'cpl', 'msi', 'msp', 'mst', 'msix', 'msixbundle', 'appx', 'appxbundle', 'appinstaller', //
    'bat', 'cmd', 'ps1', 'psm1', 'psd1', 'vbs', 'vbe', 'js', 'jse', 'ws', 'wsf', 'wsh', 'wsc', 'sct', 'hta', 'jar', 'jnlp', //
    'lnk', 'url', 'website', 'scf', 'reg', 'inf', 'ins', 'isp', 'gadget', 'application', 'chm', 'hlp', 'dll', 'ocx', 'sys', //
    'iso', 'img', 'vhd', 'vhdx', 'library-ms', 'search-ms', 'settingcontent-ms', 'theme', 'themepack', 'xll', 'wll', //
    'app', 'pkg', 'mpkg', 'dmg', 'command', 'tool', 'workflow', 'action', 'scpt', 'applescript', 'terminal', 'webloc', 'inetloc', //
    'sh', 'bash', 'zsh', 'csh', 'ksh', 'run', 'desktop', 'appimage', 'deb', 'rpm', 'flatpakref', 'py', 'pyw', 'pl', 'rb', 'php', //
    'apk', 'apks', 'xapk', 'aab', 'ipa', 'mobileconfig',
  };

  /// Nome senza caratteri che cambiano cartella, che non si vedono o che
  /// invertono la scrittura (con U+202E un .exe può sembrare un .pdf).
  static String safeName(String name) {
    var n = name
        .replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001f\u007f]'), '_')
        .replaceAll(RegExp(r'[\u200b-\u200f\u202a-\u202e\u2060-\u2069\ufeff]'), '')
        .replaceAll(RegExp(r'[. ]+$'), '')
        .trim();
    if (n.length > 150) {
      final dot = n.lastIndexOf('.');
      final ext = dot > 0 && n.length - dot <= 12 ? n.substring(dot) : '';
      n = n.substring(0, 150 - ext.length) + ext;
    }
    // Nomi riservati di Windows.
    if (RegExp(r'^(con|prn|aux|nul|com\d|lpt\d)(\.|$)', caseSensitive: false).hasMatch(n)) n = '_$n';
    return n.isEmpty || n == '_' ? 'documento' : n;
  }

  /// Vero se il file, per nome o per contenuto, è un programma.
  static bool isExecutable(ContainedFile f) {
    final n = safeName(f.name).toLowerCase();
    final dot = n.lastIndexOf('.');
    if (dot >= 0 && _executable.contains(n.substring(dot + 1))) return true;
    final b = f.bytes;
    bool starts(List<int> m) => b.length >= m.length && [for (var i = 0; i < m.length; i++) b[i] == m[i]].every((x) => x);
    return starts(const [0x4d, 0x5a]) || // Windows
        starts(const [0x7f, 0x45, 0x4c, 0x46]) || // Linux
        starts(const [0xcf, 0xfa, 0xed, 0xfe]) || // macOS
        starts(const [0xca, 0xfe, 0xba, 0xbe]) || // macOS, Java
        starts(const [0x23, 0x21]); // script
  }

  /// Scrive una copia temporanea di [f] da aprire con un'altra app. Lancia
  /// [ExecutableFileException] se è un programma.
  Future<File> write(ContainedFile f) async {
    if (isExecutable(f)) throw ExecutableFileException(f.name);
    final sep = Platform.pathSeparator;
    final dir = Directory('${_root.path}$sep${f.fingerprint.substring(0, 12)}');
    await dir.create(recursive: true);
    final out = File('${dir.path}$sep${safeName(f.name)}');
    await out.writeAsBytes(f.bytes, flush: true);
    await _markAsDownloaded(out);
    return out;
  }

  /// Segna il file come scaricato, così Office e gli altri programmi lo aprono
  /// in visualizzazione protetta (Windows) e Gatekeeper lo controlla (macOS).
  static Future<void> _markAsDownloaded(File f) async {
    try {
      if (Platform.isWindows) {
        await File('${f.path}:Zone.Identifier').writeAsString('[ZoneTransfer]\r\nZoneId=3\r\n');
      } else if (Platform.isMacOS) {
        await Process.run('/usr/bin/xattr', ['-w', 'com.apple.quarantine', '0081;00000000;Firmami;', f.path]);
      }
    } on Object {
      // Dischi che non lo permettono: il file si apre comunque.
    }
  }

  /// Cancella le copie temporanee: contengono documenti dell'utente e non
  /// devono restare sul disco dopo l'uso.
  Future<void> clean() async {
    for (final d in [_root, Directory('${temporaryDirectory.path}${Platform.pathSeparator}ciesign'), Directory('${temporaryDirectory.path}${Platform.pathSeparator}firmami')]) {
      try {
        if (d.existsSync()) await d.delete(recursive: true);
      } on FileSystemException {
        // Aperto in un altro programma: si riprova al prossimo avvio.
      }
    }
  }
}
