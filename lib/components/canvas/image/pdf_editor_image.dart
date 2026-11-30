part of 'editor_image.dart';

/// One page of a PDF, shown as a picture: usually a page's background after
/// a PDF was imported. The PDF itself is opened once per note and shared by
/// all of its pages (see [AssetCache.pdfDocumentCache]).
class PdfEditorImage extends EditorImage {
  /// The PDF file's bytes, when they are held in memory rather than read
  /// from [pdfFile].
  Uint8List? pdfBytes;

  /// Which page of the PDF this shows, counting from 0.
  final int pdfPage;

  /// The PDF's file beside the note, when it is read from disk.
  File? pdfFile;

  /// Whether the page is shown with its colors inverted.
  var darkMode = false;

  /// The opened PDF, null until [firstLoad] has opened it.
  final _pdfDocument = ValueNotifier<PdfDocument?>(null);

  static final log = Logger('PdfEditorImage');

  new({
    required super.id,
    required super.assetCache,
    required this.pdfBytes,
    required this.pdfFile,
    required this.pdfPage,
    required super.pageIndex,
    required super.pageSize,
    required super.naturalSize,
    required super.onMoveImage,
    required super.onDeleteImage,
    required super.onMiscChange,
    super.onLoad,
    super.invertible,
    super.backgroundFit,
    super.newImage,
    super.dstRect,
    super.isThumbnail,
  }) : assert(!naturalSize.isEmpty, 'a PDF page must know its size'),
       assert(
         pdfBytes != null || pdfFile != null,
         'a PDF page needs the PDF\'s bytes or its file',
       ),
       // the whole page is always shown
       super(extension: '.pdf', srcRect: .zero);

  factory fromJson(
    Map<String, dynamic> json, {
    required List<Uint8List>? inlineAssets,
    bool isThumbnail = false,
    required String sbnPath,
    required AssetCache assetCache,
  }) {
    assert(const {null, '.pdf'}.contains(json['e'] as String?));

    final asset = _assetIn(json, inlineAssets, sbnPath);
    final file = asset?.file;

    final Uint8List? bytes;
    if (asset != null) {
      // read ahead by the asset cache, or else opened from the file
      bytes = file == null ? asset.inline : assetCache.get(file);
    } else {
      if (kDebugMode) {
        throw Exception('PdfEditorImage.fromJson: the entry has no PDF');
      }
      bytes = Uint8List(0);
    }

    final pdfPage = jsonInt(json['pdfi']);
    if (pdfPage == null) {
      log.warning('fromJson: the page of the pdf is missing, using the first');
    }

    final at = _Placement(json);
    return PdfEditorImage(
      id: at.id,
      assetCache: assetCache,
      pdfBytes: bytes,
      pdfFile: file,
      pdfPage: pdfPage ?? 0,
      pageIndex: at.pageIndex,
      pageSize: .infinite,
      invertible: at.invertible,
      backgroundFit: at.backgroundFit,
      onMoveImage: null,
      onDeleteImage: null,
      onMiscChange: null,
      onLoad: null,
      newImage: false,
      dstRect: at.dstRect,
      naturalSize: at.naturalSize,
      isThumbnail: isThumbnail,
    )..darkMode = json['dark'] ?? false;
  }

  @override
  Map<String, dynamic> toJson(OrderedAssetCache assets) {
    final json = super.toJson(assets);
    assert(!json.containsKey('a'));
    json
      ..['a'] = pdfFile == null
          ? assets.addBytes(pdfBytes!)
          : assets.addFile(pdfFile!)
      ..['pdfi'] = pdfPage;
    if (darkMode) json['dark'] = true;
    return json;
  }

  @override
  void moveFile(File? Function(File file) moved) {
    if (pdfFile case final file?) {
      if (moved(file) case final to?) pdfFile = to;
    }
  }

  /// The PDF this page is from, opened through the note's shared cache the
  /// first time it is needed.
  Future<PdfDocument> _openDocument() async =>
      _pdfDocument.value ??= await assetCache.pdfDocumentCache.load(
        pdfFile?.path ?? 'inline_pdf_$id.pdf',
        pdfBytes: pdfBytes,
      );

  /// Gives the page its place if the note has none for it yet, then opens
  /// the PDF and loads this page of it.
  @override
  Future<void> firstLoad() async {
    assert(srcRect.isEmpty);
    assert(!naturalSize.isEmpty);

    if (dstRect.isEmpty) {
      final fitted = pageSize == null
          ? naturalSize
          : EditorImage.resize(naturalSize, pageSize!);
      dstRect = dstRect.topLeft & fitted;
    }

    assert(id != -1, 'the image needs its id before it can load');
    final document = await _openDocument();
    await document.pages[pdfPage].ensureLoaded();
  }

  /// The text of this pdf page, kept once read so searching again is quick
  /// (the text doesn't change). Empty for a scan, which has only images.
  String? _textCache;
  Future<String> loadText() async {
    if (_textCache case final cached?) return cached;
    final page = (await _openDocument()).pages[pdfPage];
    await page.ensureLoaded();
    return _textCache = (await page.loadText())?.fullText ?? '';
  }

  /// Where [query] is on this page of the pdf, within [area] of the note's page.
  /// Nothing if the pdf page is turned.
  Future<List<Rect>> findText(String query, Rect area) async {
    if (rotation != 0) return const [];
    final words = query.trim().split(RegExp(r'\s+'));
    if (words.first.isEmpty) return const [];
    final page = (await _openDocument()).pages[pdfPage];
    await page.ensureLoaded();
    final text = await page.loadText();
    if (text == null) return const [];
    final pattern = RegExp(
      words.map(RegExp.escape).join(r'\s+'),
      caseSensitive: false,
    );
    final rects = <Rect>[];
    for (final match in pattern.allMatches(text.fullText).take(50)) {
      final chars = <Rect>[];
      for (
        var i = match.start;
        i < match.end && i < text.charRects.length;
        i++
      ) {
        final r = text.charRects[i];
        chars.add(
          Rect.fromLTRB(
            area.left + r.left / page.width * area.width,
            area.top + (page.height - r.top) / page.height * area.height,
            area.left + r.right / page.width * area.width,
            area.top + (page.height - r.bottom) / page.height * area.height,
          ),
        );
      }
      rects.addAll(mergeIntoLines(chars));
    }
    return rects;
  }

  /// The characters of a piece of text, as one box for each line it's on.
  @visibleForTesting
  static List<Rect> mergeIntoLines(List<Rect> chars) {
    final lines = <Rect>[];
    for (final char in chars) {
      if (char.isEmpty) continue;
      final line = lines.isEmpty ? null : lines.last;
      if (line != null &&
          char.center.dy > line.top &&
          char.center.dy < line.bottom) {
        lines.last = line.expandToInclude(char);
      } else {
        lines.add(char);
      }
    }
    return lines;
  }

  @override
  Future<void> loadIn() async => await super.loadIn();

  @override
  Future<bool> loadOut() async => await super.loadOut();

  /// Finishes once the PDF has been opened (straight away if it already
  /// is); [firstLoad] does the opening.
  @override
  Future<void> precache(BuildContext context) {
    if (_pdfDocument.value != null) return Future.value();

    final opened = Completer<void>();
    void whenOpened() {
      if (_pdfDocument.value == null || opened.isCompleted) return;
      opened.complete();
      _pdfDocument.removeListener(whenOpened);
    }

    _pdfDocument.addListener(whenOpened);
    return opened.future;
  }

  /// The page, drawn already: set on the copy [drawnAhead] makes.
  ui.Image? _drawn;

  /// A copy of this page that shows it drawn [width] pixels wide at once,
  /// for a picture of the note (a thumbnail, an export): [PdfPageView] draws
  /// a moment after it's built, too late for the picture, which then had a
  /// blank white page under the ink. Null if the PDF can't be drawn.
  /// Dispose the copy afterwards.
  Future<PdfEditorImage?> drawnAhead(double width) async {
    try {
      final document = await _openDocument();
      final page = document.pages[pdfPage];
      await page.ensureLoaded();
      // no bigger than [PdfPageView] draws it
      width = min(width, sqrt(_maxRenderPixels * page.width / page.height));
      final drawn = await page.render(
        fullWidth: width,
        fullHeight: width * page.height / page.width,
      );
      if (drawn == null) return null;
      try {
        final twin = copy()..newImage = false;
        // already open: the copy never opens it again
        twin._pdfDocument.value = document;
        return twin.._drawn = await drawn.createImage();
      } finally {
        drawn.dispose();
      }
    } catch (e) {
      log.warning('drawnAhead: page $pdfPage not drawn: $e');
      return null;
    }
  }

  /// An empty box of the page's size until the PDF is open, then the page.
  @override
  Widget buildImageWidget({
    required BuildContext context,
    required BoxFit? overrideBoxFit,
    required bool isBackground,
    required bool invert,
  }) {
    if (_drawn case final drawn?) {
      // laid out as [PdfPageView] lays out the page
      return InvertWidget(
        invert: invert || darkMode,
        child: Center(
          child: AspectRatio(
            aspectRatio: drawn.width / drawn.height,
            child: RawImage(image: drawn, fit: BoxFit.fill),
          ),
        ),
      );
    }
    return ValueListenableBuilder(
      valueListenable: _pdfDocument,
      builder: (context, document, _) => document == null
          ? SizedBox.fromSize(size: srcRect.size)
          : RepaintBoundary(
              // its own layer: a sharper render doesn't repaint the ink
              child: InvertWidget(
                invert: invert || darkMode,
                child: ListenableBuilder(
                  // rebuilt as a gesture settles, to render at the new zoom
                  listenable: _gesture,
                  builder: (context, _) => Stack(
                    children: [
                      PdfPageView(
                        document: document,
                        pageNumber: pdfPage + 1, // pdfrx counts pages from 1
                        decoration: const BoxDecoration(),
                        pageSizeCallback: _renderSizeFor(context),
                      ),
                      // off: one render of the part on screen took up to
                      // 0.6-1 s of GPU on the tablet, a freeze after zooming
                      if (_sharpPatchOn && InkPixelScale.of(context) != null)
                        Positioned.fill(
                          child: _SharpPdfPatch(
                            page: document.pages[pdfPage],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  /// Biggest page drawn, in pixels, about one screen: zoomed in further,
  /// [_SharpPdfPatch] draws just the part on screen. Was 6M, and each zoom
  /// step drew a new one mid-pinch, which made memory climb.
  static const _maxRenderPixels = 4200000;

  static final _gesture = Listenable.merge([
    InkCache.moving,
    InkCache.pinchZoom,
  ]);
  static bool get _gestureOn =>
      InkCache.moving.value || InkCache.pinchZoom.value;

  /// The size the page was last drawn at: kept while zooming or scrolling,
  /// so the drawn page is stretched instead of drawn again on every zoom
  /// step (a big texture upload each time, the zoom's lag spikes).
  Size? _renderSize;

  /// How big to draw the pdf page, in pixels: as big as it shows on screen,
  /// not as big as its full size on the page. Each page used to be drawn at up
  /// to 300 dpi, around 9M pixels, even as a small thumbnail; now it's drawn
  /// again more sharply when zoomed in.
  PdfPageViewSizeCallback? _renderSizeFor(BuildContext context) {
    final pixelScale = InkPixelScale.of(context);
    if (pixelScale == null || pixelScale <= 0 || !pixelScale.isFinite) {
      return null;
    }
    final scale = InkCache.renderScale(pixelScale);
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    return (biggestSize, page, rotationOverride) {
      if (_gestureOn && _renderSize != null) return _renderSize!;
      final swapWH =
          ((rotationOverride ?? page.rotation).index - page.rotation.index) &
              1 ==
          1;
      final w = swapWH ? page.height : page.width;
      final h = swapWH ? page.width : page.height;
      // [biggestSize] is the laid out size in device pixels
      var fit =
          min(biggestSize.width / w, biggestSize.height / h) *
          scale /
          devicePixelRatio;
      fit = min(fit, 300 / 72);
      fit = min(fit, sqrt(_maxRenderPixels / (w * h)));
      return _renderSize = Size(w * fit, h * fit);
    };
  }

  @override
  PdfEditorImage copy() {
    final twin = PdfEditorImage(
      id: id,
      assetCache: assetCache,
      pdfBytes: pdfBytes,
      pdfFile: pdfFile,
      pdfPage: pdfPage,
      pageIndex: pageIndex,
      pageSize: .infinite,
      naturalSize: naturalSize,
      invertible: invertible,
      backgroundFit: backgroundFit,
      onMoveImage: onMoveImage,
      onDeleteImage: onDeleteImage,
      onMiscChange: onMiscChange,
      onLoad: onLoad,
      newImage: true,
      dstRect: dstRect,
      isThumbnail: isThumbnail,
    );
    twin
      ..darkMode = darkMode
      ..rotation = rotation;
    return twin;
  }

  /// Lets go of the PDF's bytes and stops listening for the document.
  @override
  void dispose() {
    _drawn?.dispose();
    _drawn = null;
    _pdfDocument.dispose();
    pdfBytes = null;
    super.dispose();
  }
}

/// The part of a PDF page on screen, drawn sharp once zooming or scrolling
/// stops, over the whole page, which is drawn no bigger than about one
/// screen and is soft when zoomed in far. Only one screenful at a time.
/// The sharp part on screen at high zoom ([_SharpPdfPatch]); off until it
/// renders in small pieces.
const _sharpPatchOn = false;

class _SharpPdfPatch extends StatefulWidget {
  const _SharpPdfPatch({required this.page});


  final PdfPage page;

  @override
  State<_SharpPdfPatch> createState() => _SharpPdfPatchState();
}

class _SharpPdfPatchState extends State<_SharpPdfPatch> {
  ui.Image? _image;

  /// Where [_image] goes, in this widget's own coordinates.
  Rect? _rect;
  PdfPageRenderCancellationToken? _cancel;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    PdfEditorImage._gesture.addListener(_update);
    WidgetsBinding.instance.addPostFrameCallback((_) => _update());
  }

  @override
  void didUpdateWidget(_SharpPdfPatch oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _update());
  }

  @override
  void dispose() {
    PdfEditorImage._gesture.removeListener(_update);
    _cancel?.cancel();
    _image?.dispose();
    super.dispose();
  }

  Future<void> _update() async {
    if (!mounted || PdfEditorImage._gestureOn) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) return;
    final view = View.of(context);
    final screen = Offset.zero & (view.physicalSize / view.devicePixelRatio);
    final toScreen = box.getTransformTo(null);
    // device pixels per unit of this box
    final s = toScreen.getMaxScaleOnAxis() * view.devicePixelRatio;
    final fullW = box.size.width * s, fullH = box.size.height * s;
    final ask = ++_asked;
    // the whole page drawn as sharp as the screen shows it already
    if (fullW * fullH <= PdfEditorImage._maxRenderPixels * 1.1) {
      if (_image != null) _drop();
      return;
    }
    final visible = MatrixUtils.inverseTransformRect(
      toScreen,
      screen,
    ).intersect(Offset.zero & box.size);
    if (visible.isEmpty) return _drop();
    if (_rect != null && _image != null &&
        (_image!.width - visible.width * s).abs() < 2 &&
        _rect!.contains(visible.topLeft) &&
        _rect!.contains(visible.bottomRight - const Offset(.01, .01))) {
      return; // already drawn at this zoom
    }
    _cancel?.cancel();
    final cancel = _cancel = widget.page.createCancellationToken();
    final watch = Stopwatch()..start();
    final drawn = await widget.page.render(
      x: (visible.left * s).floor(),
      y: (visible.top * s).floor(),
      width: (visible.width * s).ceil(),
      height: (visible.height * s).ceil(),
      fullWidth: fullW,
      fullHeight: fullH,
      cancellationToken: cancel,
    );
    if (drawn == null) return;
    try {
      final image = await drawn.createImage();
      LagRecorder.addSpan(
        'sharp pdf part (background)',
        watch.elapsedMicroseconds,
      );
      if (!mounted || ask != _asked) return image.dispose();
      _image?.dispose();
      setState(() {
        _image = image;
        _rect = Rect.fromLTWH(
          (visible.left * s).floor() / s,
          (visible.top * s).floor() / s,
          image.width / s,
          image.height / s,
        );
      });
    } finally {
      drawn.dispose();
    }
  }

  void _drop() {
    if (_image == null) return;
    _image!.dispose();
    setState(() => _image = _rect = null);
  }

  @override
  Widget build(BuildContext context) {
    final image = _image, rect = _rect;
    if (image == null || rect == null) return const SizedBox.expand();
    return Stack(
      children: [
        Positioned.fromRect(
          rect: rect,
          child: RawImage(image: image, fit: BoxFit.fill),
        ),
      ],
    );
  }
}
