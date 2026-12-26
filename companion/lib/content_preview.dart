import 'dart:convert';

import 'package:ciesign_ades/ciesign_ades.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' as rx;

/// Anteprima di un file: PDF, immagine o testo. Per gli altri tipi propone
/// di aprirli con un'altra app.
class ContentPreview extends StatelessWidget {
  const ContentPreview({super.key, required this.file, required this.onOpenExternal});

  final ContainedFile file;
  final VoidCallback onOpenExternal;

  /// Oltre questa misura il testo rallenterebbe l'interfaccia.
  static const _maxText = 512 * 1024;

  @override
  Widget build(BuildContext context) {
    final f = file;
    switch (f.kind) {
      case ContentKind.pdf:
        return ColoredBox(
          color: Colors.grey.shade300,
          child: rx.PdfViewer.data(
            f.bytes,
            sourceName: '${f.fingerprint}.pdf',
            params: rx.PdfViewerParams(backgroundColor: Colors.grey.shade300),
          ),
        );
      case ContentKind.image:
        return InteractiveViewer(
          child: Center(
            child: Image.memory(
              f.bytes,
              semanticLabel: 'Immagine ${f.name}',
              // Un'immagine enorme si decodifica a misura di schermo.
              cacheWidth: 2048,
              errorBuilder: (_, _, _) => const Text('Immagine non leggibile'),
            ),
          ),
        );
      case ContentKind.text || ContentKind.xml:
        final cut = f.bytes.length > _maxText;
        final text = utf8.decode(cut ? f.bytes.sublist(0, _maxText) : f.bytes, allowMalformed: true);
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SelectableText(
            cut ? '$text\n\n[Il testo continua: aprilo con un\'altra app per leggerlo tutto]' : text,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        );
      default:
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.insert_drive_file_outlined, size: 64),
                const SizedBox(height: 12),
                Text(f.note ?? 'Anteprima non disponibile per ${f.name}.', textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton.tonalIcon(
                  onPressed: onOpenExternal,
                  icon: const Icon(Icons.open_in_new),
                  label: const Text("Apri con un'altra app"),
                ),
              ],
            ),
          ),
        );
    }
  }
}
