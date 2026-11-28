import 'dart:convert';

import 'package:badnotes/components/canvas/image/editor_image.dart';
import 'package:badnotes/components/editor/handwriting_ocr.dart';
import 'package:badnotes/components/editor/sticky_note_dialog.dart';
import 'package:badnotes/data/editor/editor_core_info.dart';
import 'package:badnotes/data/editor/page.dart';
import 'package:badnotes/data/file_manager/file_manager.dart';
import 'package:badnotes/data/flavor_config.dart';
import 'package:badnotes/pages/home/search.dart';
import 'package:flutter_test/flutter_test.dart';

import 'utils/test_mock_channel_handlers.dart';

/// A page with nothing written on it, only a text box saying [text].
EditorPage _pageWithTextBox(String text) {
  final page = EditorPage();
  page.images.add(
    SvgEditorImage(
      id: 1,
      svgString: stickyNoteToSvg(StickyNoteResult(text, null)),
      svgFile: null,
      pageIndex: 0,
      pageSize: EditorPage.defaultSize,
      onMoveImage: null,
      onDeleteImage: null,
      onMiscChange: null,
      assetCache: EditorCoreInfo(filePath: '').assetCache,
    ),
  );
  return page;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  FlavorConfig.setup();
  setUpAll(FileManager.init);

  const folder = '/search_typed_pdf_test';

  test('Typed text of a page without strokes is indexed, no OCR', () async {
    const note = '$folder/typed';
    final page = _pageWithTextBox('Mitochondria powerhouse');
    page.quill.controller.document.insert(0, 'Lined text');
    expect(page.strokes, isEmpty);
    await FileManager.writeFile('$note.sbn2', utf8.encode('{}'), awaitWrite: true);

    await HandwritingOcr.indexNote(note, [page], handwriting: false);

    final read = HandwritingOcr.readPages(note);
    expect(read, hasLength(1));
    expect(read.first.typed, contains('Mitochondria powerhouse'));
    expect(read.first.typed, contains('Lined text'));
    expect(read.first.lines, isEmpty);
  });

  test('An old index (no `pf`) still loads, its PDF text read again', () {
    final pages = HandwritingOcr.parseIndex(
      jsonEncode({
        'v': 1,
        'pages': [
          {'k': 'en:0:0:0', 'x': 'hello'},
          {'k': 'en:0:0:0', 'p': 'pdf words'},
        ],
      }),
    );
    expect(pages.map((p) => p.typed), ['hello', '']);
    expect(pages.map((p) => p.pdf), ['', 'pdf words']);
    expect(pages.map((p) => p.pdfOf), [null, null]);
    const read = OcrPage(key: '', pdf: 'a', pdfOf: '0:595x842');
    expect(OcrPage.fromJson(read.toJson()).pdfOf, '0:595x842');
  });

  test('Search finds a note by its typed text and by its PDF text', () async {
    const typedNote = '$folder/biology';
    const pdfNote = '$folder/physics';
    for (final note in [typedNote, pdfNote]) {
      await FileManager.writeFile(
        '$note.sbn2',
        utf8.encode('{}'),
        awaitWrite: true,
      );
    }
    await HandwritingOcr.indexNote(typedNote, [
      EditorPage(),
      _pageWithTextBox('Photosynthesis in leaves'),
    ], handwriting: false);
    // pdfium isn't there in tests: the index as a read PDF leaves it
    await FileManager.getFile('$pdfNote.ocr.json').writeAsString(
      jsonEncode({
        'v': HandwritingOcr.indexVersion,
        'pages': [
          const OcrPage(
            key: '',
            pdf: 'Newton’s laws of motion',
            pdfOf: '0:595x842',
          ).toJson(),
        ],
      }),
    );

    final docs = await SearchIndex.docs;
    (String, int)? find(String q) {
      for (final doc in docs) {
        for (final (i, text) in doc.pages.indexed) {
          if (matchesQuery(text, q.toLowerCase())) return (doc.path, i);
        }
      }
      return null;
    }

    expect(find('PHOTOSYNTHESIS'), (typedNote, 1));
    expect(find('laws of motion'), (pdfNote, 0));
  });
}
