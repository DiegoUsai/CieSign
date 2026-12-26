import 'package:ciesign_ades/ciesign_ades.dart';
import 'package:material_ui/material_ui.dart';

import 'content_preview.dart';
import 'workspace.dart';

/// Documento inviato dal PC e già confrontato con l'impronta da firmare
/// (UC10): si legge qui, sul dispositivo che firma.
class RequestedDocumentPage extends StatefulWidget {
  const RequestedDocumentPage({super.key, required this.tree});

  final ContainedFile tree;

  @override
  State<RequestedDocumentPage> createState() => _RequestedDocumentPageState();
}

class _RequestedDocumentPageState extends State<RequestedDocumentPage> {
  late ContainedFile _viewing = MobileWorkspace.defaultView(widget.tree);

  Future<void> _external(ContainedFile f) async {
    final err = await openWithOtherApp(f);
    if (err != null && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
  }

  @override
  Widget build(BuildContext context) {
    final files = widget.tree.readableFiles;
    return Scaffold(
      appBar: AppBar(title: Text(widget.tree.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (files.length > 1)
              SizedBox(
                height: 56,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.all(8),
                  children: [
                    for (final f in files)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: ChoiceChip(
                          label: Text(f.name),
                          selected: f == _viewing,
                          onSelected: (_) => f.kind.hasPreview ? setState(() => _viewing = f) : _external(f),
                        ),
                      ),
                  ],
                ),
              ),
            Expanded(child: ContentPreview(file: _viewing, onOpenExternal: () => _external(_viewing))),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Torna alla firma')),
        ),
      ),
    );
  }
}
