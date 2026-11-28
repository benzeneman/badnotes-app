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

  /// The text on this page of the pdf. Empty for a scan, which has only images.
  Future<String> loadText() async {
    final page = (await _openDocument()).pages[pdfPage];
    await page.ensureLoaded();
    return (await page.loadText())?.fullText ?? '';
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
          : InvertWidget(
              invert: invert || darkMode,
              child: Stack(
                fit: StackFit.passthrough,
                children: [
                  PdfPageView(
                    document: document,
                    pageNumber: pdfPage + 1, // pdfrx counts pages from 1
                    decoration: const BoxDecoration(),
                    pageSizeCallback: _renderSizeFor(context),
                  ),
                  if (!isThumbnail && InkPixelScale.of(context) != null)
                    Positioned.fill(
                      child: _PdfSharpPart(
                        document: document,
                        pageNumber: pdfPage + 1,
                      ),
                    ),
                ],
              ),
            ),
    );
  }

  /// Biggest page drawn, in pixels, as with [InkCache.maxPixels].
  static const _maxRenderPixels = 6000000;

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
    final zoom = InkPixelScale.zoomOf(context);
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    return (biggestSize, page, rotationOverride) {
      final swapWH =
          ((rotationOverride ?? page.rotation).index - page.rotation.index) &
              1 ==
          1;
      return rasterSize(
        laidOut: biggestSize,
        page: swapWH ? Size(page.height, page.width) : page.size,
        scale: scale,
        devicePixelRatio: devicePixelRatio,
        zoom: zoom,
      );
    };
  }

  /// How big, in pixels, to draw a pdf [page] (its size in points) laid out
  /// [laidOut] device pixels big on a page drawn at [scale] pixels per unit,
  /// with the view at [zoom].
  ///
  /// Twice as big as it shows, from 100% on: a pinch doesn't draw it again
  /// (it's only shown bigger), so zooming in up to twice as far stays sharp.
  /// Zoomed out, where many pages show at once, only as big as it shows.
  /// Never past 300 dpi or [_maxRenderPixels]; past those, the part on screen
  /// is drawn over it, see [_PdfSharpPart].
  @visibleForTesting
  static Size rasterSize({
    required Size laidOut,
    required Size page,
    required double scale,
    required double devicePixelRatio,
    double zoom = 1,
  }) {
    final w = page.width, h = page.height;
    // [laidOut] is the laid out size in device pixels
    var fit =
        min(laidOut.width / w, laidOut.height / h) * scale / devicePixelRatio;
    if (zoom >= 0.9) fit *= 2;
    fit = min(fit, 300 / 72);
    fit = min(fit, sqrt(_maxRenderPixels / (w * h)));
    return Size(w * fit, h * fit);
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

/// The part of a pdf page on screen, drawn at the zoom it's shown at, over
/// [PdfPageView]'s picture of the whole page when that's too small to be sharp
/// there (see [PdfEditorImage.rasterSize]). Drawn once the zoom stops
/// changing (also while the fingers rest in the middle of a pinch) or a
/// scroll stops, off the frame; the picture under it shows meanwhile.
class _PdfSharpPart extends StatefulWidget {
  const new({required this.document, required this.pageNumber});

  final PdfDocument document;

  /// Counting from 1, as pdfrx does.
  final int pageNumber;

  @override
  State<_PdfSharpPart> createState() => _PdfSharpPartState();
}

class _PdfSharpPartState extends State<_PdfSharpPart> {
  ui.Image? _image;

  /// Where [_image] goes, in this widget's units.
  Rect _at = Rect.zero;

  var _attempt = 0;
  PdfPageRenderCancellationToken? _cancel;

  // as of the last build
  var _devicePixelRatio = 1.0;
  var _screen = Rect.zero;
  double? _pixelScale;
  var _zoom = 1.0;

  @override
  void initState() {
    super.initState();
    InkCache.zoomStopped.addListener(_draw);
    InkCache.moving.addListener(_stoppedMoving);
    // opened zoomed in
    WidgetsBinding.instance.addPostFrameCallback((_) => _draw());
  }

  void _stoppedMoving() {
    if (!InkCache.moving.value) _draw();
  }

  /// Draws the part on screen at the zoom shown, if the picture of the whole
  /// page isn't sharp enough there; or lets go of the part, if it is.
  Future<void> _draw() async {
    if (!mounted) return;
    final box = context.findRenderObject();
    final pixelScale = _pixelScale;
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    if (pixelScale == null || box.size.isEmpty) return;
    final page = widget.document.pages[widget.pageNumber - 1];
    if (page.width <= 0 || page.height <= 0) return;
    final devicePixelRatio = _devicePixelRatio;
    // where [PdfPageView] puts the page in this box
    final pageRect = Alignment.center.inscribe(
      applyBoxFit(BoxFit.contain, page.size, box.size).destination,
      Offset.zero & box.size,
    );
    final toScreen = box.getTransformTo(null);
    final fromScreen = Matrix4.tryInvert(toScreen);
    if (fromScreen == null) return;
    // device pixels for each unit of this box, as shown now
    final pixels = toScreen.getMaxScaleOnAxis() * devicePixelRatio;
    final fullWidth = pageRect.width * pixels;
    final fullHeight = pageRect.height * pixels;
    final whole = PdfEditorImage.rasterSize(
      laidOut: box.size * devicePixelRatio,
      page: page.size,
      scale: InkCache.renderScale(pixelScale),
      devicePixelRatio: devicePixelRatio,
      zoom: _zoom,
    );
    final shown = MatrixUtils.transformRect(
      fromScreen,
      _screen,
    ).intersect(pageRect);
    // the picture of the whole page is sharp enough, or none of it shows
    if (fullWidth <= whole.width * 1.05 ||
        shown.width <= 0 ||
        shown.height <= 0) {
      _attempt++;
      _cancel?.cancel();
      if (_image != null) setState(_letGo);
      return;
    }
    final x = ((shown.left - pageRect.left) * pixels).floor();
    final y = ((shown.top - pageRect.top) * pixels).floor();
    final width = (shown.width * pixels).ceil();
    final height = (shown.height * pixels).ceil();
    // no bigger than a screen; a big screen zoomed in is left as it is
    if (width * height > 2 * PdfEditorImage._maxRenderPixels) return;
    final attempt = ++_attempt;
    _cancel?.cancel();
    final cancel = _cancel = page.createCancellationToken();
    try {
      final drawn = await page.render(
        x: x,
        y: y,
        width: width,
        height: height,
        fullWidth: fullWidth,
        fullHeight: fullHeight,
        cancellationToken: cancel,
      );
      if (drawn == null) return;
      try {
        if (attempt != _attempt || !mounted) return;
        final image = await drawn.createImage();
        if (attempt != _attempt || !mounted) return image.dispose();
        setState(() {
          _letGo();
          _image = image;
          _at = Rect.fromLTWH(
            pageRect.left + x / pixels,
            pageRect.top + y / pixels,
            width / pixels,
            height / pixels,
          );
        });
      } finally {
        drawn.dispose();
      }
    } catch (e) {
      PdfEditorImage.log.fine(
        'part of page ${widget.pageNumber} not drawn: $e',
      );
    }
  }

  void _letGo() {
    _image?.dispose();
    _image = null;
  }

  @override
  void dispose() {
    InkCache.zoomStopped.removeListener(_draw);
    InkCache.moving.removeListener(_stoppedMoving);
    _attempt++;
    _cancel?.cancel();
    _letGo();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    _screen = Offset.zero & MediaQuery.sizeOf(context);
    final ink = context.dependOnInheritedWidgetOfExactType<InkPixelScale>();
    _pixelScale = ink?.pixelScale;
    _zoom = ink?.zoom ?? 1;
    final image = _image;
    if (image == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: Stack(
        children: [
          Positioned.fromRect(
            rect: _at,
            child: RawImage(image: image, fit: BoxFit.fill),
          ),
        ],
      ),
    );
  }
}
