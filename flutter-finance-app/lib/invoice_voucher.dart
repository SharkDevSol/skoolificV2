import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'api.dart';
import 'brand.dart';
import 'l10n.dart';
import 'native_common.dart';
import 'theme.dart';

Future<void> showInvoiceVoucher(BuildContext context, String branch, String invoiceId) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => InvoiceVoucherSheet(branch: branch, invoiceId: invoiceId),
  );
}

String _money(dynamic v) => fmtNum(v);

String _amountInWords(num amount) {
  final n = amount.round();
  if (n == 0) return 'Zero Birr Only';
  const ones = ['', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine', 'Ten', 'Eleven', 'Twelve', 'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen', 'Seventeen', 'Eighteen', 'Nineteen'];
  const tens = ['', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'];
  String under1000(int x) {
    if (x <= 0) return '';
    if (x < 20) return ones[x];
    if (x < 100) return '${tens[x ~/ 10]}${x % 10 == 0 ? '' : '-${ones[x % 10]}'}';
    final h = x ~/ 100;
    final rem = x % 100;
    return '${ones[h]} Hundred${rem == 0 ? '' : ' and ${under1000(rem)}'}';
  }
  String conv(int x) {
    if (x >= 1000000) return '${conv(x ~/ 1000000)} Million${x % 1000000 == 0 ? '' : ' ${conv(x % 1000000)}'}';
    if (x >= 1000) return '${conv(x ~/ 1000)} Thousand${x % 1000 == 0 ? '' : ' ${under1000(x % 1000)}'}';
    return under1000(x);
  }
  return '${conv(n)} Birr Only';
}

class InvoiceVoucherSheet extends StatefulWidget {
  const InvoiceVoucherSheet({super.key, required this.branch, required this.invoiceId});
  final String branch;
  final String invoiceId;

  @override
  State<InvoiceVoucherSheet> createState() => _InvoiceVoucherSheetState();
}

class _InvoiceVoucherSheetState extends State<InvoiceVoucherSheet> {
  final GlobalKey _voucherKey = GlobalKey();
  final TransformationController _transform = TransformationController();
  Size? _viewport;
  double _zoom = 1.0;
  bool _didInitialFit = false;
  bool _loading = true;
  bool _exporting = false;
  String? _error;
  String? _exportError;
  Map<String, dynamic> _invoice = {};
  Map<String, dynamic> _receipt = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _fitToScreen() {
    final vp = _viewport;
    if (vp == null || vp.width <= 0 || vp.height <= 0) return;
    final target = ((vp.width - 12) / 980.0).clamp(0.2, 1.0).toDouble();
    final tx = ((vp.width - 980 * target) / 2).clamp(0.0, double.infinity).toDouble();
    _transform.value = Matrix4.identity()
      ..translate(tx, 8.0)
      ..scale(target);
    if (!mounted) return;
    setState(() {
      _zoom = target;
      _didInitialFit = true;
    });
  }

  void _changeZoom(double factor) {
    final vp = _viewport;
    if (vp == null || vp.width <= 0 || vp.height <= 0) return;
    final target = (_zoom * factor).clamp(0.2, 3.5).toDouble();
    final focal = Offset(vp.width / 2, vp.height / 2);
    Offset scene;
    try {
      final inverse = Matrix4.inverted(_transform.value);
      scene = MatrixUtils.transformPoint(inverse, focal);
    } catch (_) {
      scene = Offset(490 * _zoom, 260 * _zoom);
    }
    _transform.value = Matrix4.identity()
      ..translate(focal.dx - scene.dx * target, focal.dy - scene.dy * target)
      ..scale(target);
    setState(() {
      _zoom = target;
      _didInitialFit = true;
    });
  }

  Future<void> _showDownloadResult({required bool success, required String title, required String message}) async {
    if (!mounted) return;
    showSnack(context, success ? '$title: $message' : message, error: !success);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(success ? Icons.check_circle_rounded : Icons.error_rounded, color: success ? const Color(0xFF107C41) : const Color(0xFFD64545)),
            const SizedBox(width: 8),
            Expanded(child: T(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900))),
          ],
        ),
        content: SingleChildScrollView(
          child: Text(message, style: const TextStyle(fontSize: 13, height: 1.4)),
        ),
        actions: [
          FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const T('OK')),
        ],
      ),
    );
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final results = await Future.wait([
      Api.getBranchJson('/finance/invoices/${widget.invoiceId}', widget.branch),
      Api.getBranchJson('/finance/monthly-payments-view/invoice/${widget.invoiceId}/receipt-details', widget.branch),
    ]);
    if (!mounted) return;
    final invRes = results[0];
    final recRes = results[1];
    if (invRes.status == 200 && invRes.map != null) {
      setState(() {
        _invoice = Map<String, dynamic>.from(invRes.map!);
        _receipt = recRes.data ?? <String, dynamic>{};
        _loading = false;
        _didInitialFit = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fitToScreen();
      });
    } else {
      setState(() {
        _loading = false;
        _error = errorText(invRes, 'Could not load invoice');
      });
    }
  }

  Future<Uint8List> _captureBytes() async {
    // Make sure the landscape voucher has completed a paint pass.
    await WidgetsBinding.instance.endOfFrame;
    await Future.delayed(const Duration(milliseconds: 80));
    final boundary = _voucherKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) throw Exception('Voucher render object not found');
    if (boundary.debugNeedsPaint) {
      await WidgetsBinding.instance.endOfFrame;
      await Future.delayed(const Duration(milliseconds: 80));
    }
    final image = await boundary.toImage(pixelRatio: 2.6);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData == null) throw Exception('Could not encode PNG');
    return byteData.buffer.asUint8List();
  }

  String _fileName() {
    final rawName = (_invoice['invoiceNumber'] ?? _invoice['invoiceRefCode'] ?? widget.invoiceId).toString();
    final safeName = rawName.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return 'invoice_$safeName.png';
  }

  Future<File> _writeFile(Uint8List bytes) async {
    Directory? dir;
    try { dir = await getDownloadsDirectory(); } catch (_) {}
    if (dir == null) {
      try { dir = await getExternalStorageDirectory(); } catch (_) {}
    }
    dir ??= await getApplicationDocumentsDirectory();
    final outDir = Directory('${dir.path}${Platform.pathSeparator}finance_invoices');
    if (!await outDir.exists()) await outDir.create(recursive: true);
    final file = File('${outDir.path}${Platform.pathSeparator}${_fileName()}');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  Future<void> _downloadImage() async {
    if (_exporting) return;
    setState(() { _exporting = true; _exportError = null; });
    try {
      final bytes = await _captureBytes();
      final name = _fileName();
      String? savedToGallery;
      try {
        savedToGallery = await const MethodChannel('skoolific/save_image')
            .invokeMethod<String>('saveImageToGallery', {'bytes': bytes, 'fileName': name});
      } catch (_) {
        savedToGallery = null;
      }
      if (!mounted) return;
      if (savedToGallery != null && savedToGallery.isNotEmpty) {
        setState(() => _exporting = false);
        final savedLabel = tr('Saved to Gallery');
        await _showDownloadResult(
          success: true,
          title: tr('Image saved'),
          message: '$savedLabel: Pictures/Skoolific/$name',
        );
      } else {
        // Older Android versions without MediaStore access: save inside the
        // app folder and open the system share/save sheet so the user can
        // store the image in Files or Photos.
        final file = await _writeFile(bytes);
        if (!mounted) return;
        setState(() => _exporting = false);
        final invNo = (_invoice['invoiceNumber'] ?? '').toString();
        try {
          await Share.shareXFiles(
            [XFile(file.path, mimeType: 'image/png')],
            text: '$appTitle - Receipt $invNo',
            subject: 'Receipt $invNo',
          );
        } catch (_) {}
        if (!mounted) return;
        final savedLabel = tr('Saved on this phone');
        await _showDownloadResult(
          success: true,
          title: tr('Image saved'),
          message: '$savedLabel: ${file.path}',
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() { _exporting = false; _exportError = 'Download failed: $e'; });
      await _showDownloadResult(
        success: false,
        title: tr('Download failed'),
        message: _exportError!,
      );
    }
  }

  Future<void> _shareImage() async {
    if (_exporting) return;
    setState(() { _exporting = true; _exportError = null; });
    try {
      final file = await _writeFile(await _captureBytes());
      if (!mounted) return;
      setState(() => _exporting = false);
      final invNo = (_invoice['invoiceNumber'] ?? '').toString();
      await Share.shareXFiles(
        [XFile(file.path, mimeType: 'image/png')],
        text: '$appTitle - Receipt $invNo',
        subject: 'Receipt $invNo',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() { _exporting = false; _exportError = 'Could not share/download: $e'; });
      showSnack(context, _exportError!, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final inv = _invoice;
    final rec = _receipt;
    final invNo = (inv['invoiceNumber'] ?? '').toString();
    return Container(
      height: MediaQuery.of(context).size.height * 0.95,
      margin: const EdgeInsets.only(top: 22),
      decoration: BoxDecoration(color: AppColors.scaffold(dark), borderRadius: const BorderRadius.vertical(top: Radius.circular(22))),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Container(margin: const EdgeInsets.only(top: 8), width: 38, height: 4, decoration: BoxDecoration(color: AppColors.line(dark), borderRadius: BorderRadius.circular(99))),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
              child: Row(
                children: [
                  Icon(Icons.receipt_long_rounded, color: AppColors.primary, size: 23),
                  const SizedBox(width: 8),
                  Expanded(child: T('Invoice / Receipt', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900, color: text))),
                  IconButton(onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const LoadingState(message: 'Loading invoice...')
                  : _error != null
                      ? ErrorState(message: _error!, onRetry: _load)
                      : Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                              child: T('Pinch with two fingers or use - and + to zoom out and in. Wide landscape receipt (web size).', style: TextStyle(fontSize: 10.6, color: AppColors.muted(dark))),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    tooltip: tr('Zoom out'),
                                    onPressed: () => _changeZoom(1 / 1.25),
                                    icon: const Icon(Icons.zoom_out_rounded),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                    decoration: BoxDecoration(color: AppColors.card(dark), borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.line(dark))),
                                    child: T('${(_zoom * 100).round()}%', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: text)),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    tooltip: tr('Zoom in'),
                                    onPressed: () => _changeZoom(1.25),
                                    icon: const Icon(Icons.zoom_in_rounded),
                                  ),
                                  TextButton.icon(
                                    onPressed: _fitToScreen,
                                    icon: const Icon(Icons.fit_screen_rounded, size: 17),
                                    label: const T('Fit', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5)),
                                  ),
                                ],
                              ),
                            ),
                            Expanded(
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  _viewport = constraints.biggest;
                                  if (!_didInitialFit && constraints.maxWidth > 0) {
                                    WidgetsBinding.instance.addPostFrameCallback((_) {
                                      if (mounted && !_didInitialFit) _fitToScreen();
                                    });
                                  }
                                  return ClipRect(
                                    child: InteractiveViewer(
                                      transformationController: _transform,
                                      constrained: false,
                                      minScale: 0.2,
                                      maxScale: 3.5,
                                      boundaryMargin: const EdgeInsets.all(400),
                                      clipBehavior: Clip.none,
                                      child: RepaintBoundary(
                                        key: _voucherKey,
                                        child: SizedBox(
                                          width: 980,
                                          child: _buildVoucher(context, inv, rec, invNo),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                            if (_exportError != null)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
                                child: T(_exportError!, style: const TextStyle(color: Color(0xFFD64545), fontSize: 10.8, fontWeight: FontWeight.w700)),
                              ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: _exporting ? null : _downloadImage,
                                      icon: _exporting
                                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                          : const Icon(Icons.download_rounded, size: 18),
                                      label: T(_exporting ? 'Please wait...' : 'Download Image', style: const TextStyle(fontWeight: FontWeight.w800)),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: FilledButton.icon(
                                      onPressed: _exporting ? null : _shareImage,
                                      style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                                      icon: const Icon(Icons.share_rounded, size: 18),
                                      label: T('Share Invoice', style: const TextStyle(fontWeight: FontWeight.w800)),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVoucher(BuildContext context, Map<String, dynamic> inv, Map<String, dynamic> rec, String invNo) {
    final paper = kHadraawi ? const Color(0xFFF6F1FA) : (kNoble ? const Color(0xFFF4F7F8) : const Color(0xFFF2E7CE));
    final paperLight = kHadraawi ? Colors.white : (kNoble ? Colors.white : const Color(0xFFFAF3E2));
    final maroon = kHadraawi ? const Color(0xFF5A1BA8) : (kNoble ? const Color(0xFF00546C) : const Color(0xFF6E2138));
    final maroonDark = kHadraawi ? const Color(0xFF3B0A78) : (kNoble ? const Color(0xFF0A3A4A) : const Color(0xFF4A1626));
    final purple = kHadraawi ? const Color(0xFF7B16E6) : (kNoble ? const Color(0xFF6B3F1A) : const Color(0xFF6B3FA0));
    final green = kHadraawi ? const Color(0xFFB7791F) : (kNoble ? const Color(0xFF6B3F1A) : const Color(0xFF1F7A4D));
    final ink = kHadraawi ? const Color(0xFF271933) : (kNoble ? const Color(0xFF17272D) : const Color(0xFF2B2118));
    final inkSoft = kHadraawi ? const Color(0xFF665478) : (kNoble ? const Color(0xFF4C5C62) : const Color(0xFF5B4C3B));
    final hairline = kHadraawi ? const Color(0xFFD4C2E8) : (kNoble ? const Color(0xFFAFC3C9) : const Color(0xFFC6AD82));
    final gold = kHadraawi ? const Color(0xFFE59A3A) : (kNoble ? const Color(0xFF00546C) : const Color(0xFFF0BE3D));
    final orange = kHadraawi ? const Color(0xFFC77A1E) : (kNoble ? const Color(0xFF6B3F1A) : const Color(0xFFE07C1E));
    final stampRed = kHadraawi ? const Color(0xFFB7791F) : (kNoble ? const Color(0xFF6B3F1A) : const Color(0xFFA63A2E));

    final meta = asMap(inv['metadata']);
    final items = asListOfMaps(inv['items']);
    final students = asListOfMaps(rec['students']);
    final net = toNum(inv['netAmount'] ?? rec['totalAmount']);
    final paid = toNum(inv['paidAmount'] ?? rec['totalAmount']);
    final paymentTotal = toNum(rec['totalAmount'] ?? paid);
    // When one payment covers several students/months, show the combined
    // invoice total and combined remaining balance of every invoice in it.
    final receiptNet = students.expand((s) => asListOfMaps(s['months'])).fold<double>(
        0, (sum, m) => sum + toNum(m['netAmount'] ?? m['amount']));
    final invoiceTotal = receiptNet > 0 ? receiptNet : net;
    final balance = rec['remainingBalance'] != null
        ? toNum(rec['remainingBalance'])
        : (invoiceTotal - paid > 0 ? invoiceTotal - paid : 0.0);
    final status = (inv['status'] ?? '').toString();
    final paidOff = status == 'PAID' || (paid > 0 && balance <= 0.009);
    final hasPayment = paid > 0.009 || paymentTotal > 0.009;
    final studentName = (rec['studentName'] ?? inv['studentName'] ?? 'Student').toString();
    final className = (rec['className'] ?? inv['className'] ?? '-').toString();
    final month = (rec['month'] ?? meta['month'] ?? '-').toString();
    final studentId = (rec['studentId'] ?? inv['studentId'] ?? '').toString();
    final shortId = studentId.split('-').length >= 5 ? '${studentId.split('-')[3]}/${studentId.split('-')[4]}' : studentId;
    final dateRaw = hasPayment ? (rec['paymentDate'] ?? inv['updatedAt'] ?? inv['issueDate']) : (inv['issueDate'] ?? inv['createdAt']);
    final date = dateOnly(dateRaw);
    final due = dateOnly(inv['dueDate']);
    final receiptNo = hasPayment
        ? ((rec['receiptNumber'] ?? rec['paymentReceiptNumber'] ?? inv['receiptNumber'] ?? invNo).toString())
        : ((rec['invoiceRefCode'] ?? inv['invoiceRefCode'] ?? invNo).toString());
    final method = hasPayment ? (rec['paymentMethod'] ?? '-').toString().replaceAll('_', ' ') : 'Not paid yet';
    final allStudents = students.isNotEmpty
        ? students.map((s) => '${s['studentName'] ?? 'Student'}${(s['className'] ?? '').toString().isNotEmpty ? ' (${s['className']})' : ''}').join(', ')
        : '$studentName ($className)';
    final months = students.isNotEmpty
        ? students.expand((s) => asListOfMaps(s['months'])).map((m) => (m['month'] ?? '').toString()).where((e) => e.isNotEmpty).toSet().toList()
        : <String>[month];
    final purpose = months.isNotEmpty ? 'Monthly Tuition Fee - ${months.join(', ')}' : 'Monthly Tuition Fee';
    final displayAmount = hasPayment ? (paymentTotal > 0.009 ? paymentTotal : paid) : net;

    Widget labelPair(String am, String en) => Row(
          children: [
            Text(am, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: ink)),
            const SizedBox(width: 6),
            Text(en, style: TextStyle(fontSize: 10, fontStyle: FontStyle.italic, color: inkSoft)),
          ],
        );

    Widget field(String am, String en, String value, {String? sub, bool strong = false}) => Padding(
          padding: const EdgeInsets.only(bottom: 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              labelPair(am, en),
              const SizedBox(height: 2),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.only(bottom: 3),
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: hairline, width: 1))),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(value, style: TextStyle(fontSize: strong ? 13.5 : 11.8, fontWeight: strong ? FontWeight.w900 : FontWeight.w700, color: ink)),
                    if (sub != null && sub.isNotEmpty) Text(sub, style: TextStyle(fontSize: 9.6, color: inkSoft)),
                  ],
                ),
              ),
            ],
          ),
        );

    Widget fig(String label, num value, Color color) => Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(label, style: TextStyle(fontSize: 8.5, color: inkSoft)),
            const SizedBox(height: 1),
            Text('${_money(value)} Birr', style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, fontWeight: FontWeight.w900, color: color)),
          ],
        );

    return Container(
      width: 980,
      decoration: BoxDecoration(color: paper, borderRadius: BorderRadius.circular(3), boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 18, offset: Offset(0, 8))]),
      child: Stack(
        children: [
          Positioned(left: 0, top: 0, bottom: 0, child: Container(width: 18, decoration: BoxDecoration(color: paper, border: Border(right: BorderSide(color: ink.withValues(alpha: 0.25), width: 1.5))))),
          Padding(
            padding: const EdgeInsets.fromLTRB(38, 22, 26, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // ---------- HEADER (3 columns like web) ----------
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Brand
                    Row(
                      children: [
                        Container(
                          width: 78,
                          height: 78,
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(shape: BoxShape.circle, gradient: SweepGradient(colors: [gold, orange, stampRed, orange, gold])),
                          child: Container(
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(shape: BoxShape.circle, color: paperLight, border: Border.all(color: paper, width: 2)),
                            child: Image.asset(logoSchool, fit: BoxFit.contain),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(kHadraawi ? 'HADRAAWI' : (kNoble ? 'NOBLE' : 'IQRA'), style: TextStyle(fontFamily: 'serif', fontSize: 27, fontWeight: FontWeight.w900, color: maroon, height: 1.0)),
                            Text('Academy', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 2.8, color: purple)),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(width: 22),
                    // Identity center
                    Expanded(
                      child: Column(
                        children: [
                          Text(appSchoolLine, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: maroonDark)),
                          const SizedBox(height: 2),
                          if (kHadraawi)
                            Text('Jigjiga, Ethiopia  -  HADRAAWI Academy', textAlign: TextAlign.center, style: TextStyle(fontSize: 9.5, color: inkSoft))
                          else if (kNoble)
                            Text('Jigjiga, Ethiopia  -  +251933259453  -  +251915705880', textAlign: TextAlign.center, style: TextStyle(fontSize: 9.5, color: inkSoft))
                          else
                            Text('Jigjiga, Ethiopia  -  Kindergarten, Primary, Intermediate & Secondary School', textAlign: TextAlign.center, style: TextStyle(fontSize: 9.5, color: inkSoft)),
                          const SizedBox(height: 2),
                          Text('Invoice ID: ${rec['invoiceRefCode'] ?? inv['invoiceRefCode'] ?? invNo}', textAlign: TextAlign.center, style: TextStyle(fontSize: 9, color: inkSoft)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    // Title block right
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text((kNoble || kHadraawi) ? '' : 'የገንዘብ መቀበያ ደረሰኝ', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: inkSoft)),
                        Text(hasPayment ? 'Cash Receipt Voucher' : 'Invoice', textAlign: TextAlign.right, style: TextStyle(fontFamily: 'serif', fontSize: 21, fontWeight: FontWeight.w900, color: maroon)),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text('Date', style: TextStyle(fontSize: 8, letterSpacing: 0.8, color: inkSoft)),
                                Text(date.isEmpty ? '-' : date, style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, fontWeight: FontWeight.w700, color: ink)),
                              ],
                            ),
                            const SizedBox(width: 18),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(hasPayment ? 'No.' : 'Invoice No.', style: TextStyle(fontSize: 8, letterSpacing: 0.8, color: inkSoft)),
                                Text(receiptNo, style: TextStyle(fontFamily: 'monospace', fontSize: 14, fontWeight: FontWeight.w900, color: stampRed)),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(height: 3, decoration: BoxDecoration(borderRadius: BorderRadius.circular(2), gradient: LinearGradient(colors: [stampRed, orange, gold]))),
                const SizedBox(height: 14),
                // ---------- BODY TWO COLUMNS ----------
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 11,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            field('ከ', 'All Students Paid in This Receipt', allStudents, sub: 'Primary Student ID: $shortId  |  Class: $className', strong: true),
                            field('የተከፈለበት ምክንያት', 'Purpose of Payment', purpose, sub: 'Invoice: $invNo${rec['invoiceRefCode'] != null ? '  ·  Ref: ${rec['invoiceRefCode']}' : ''}'),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: field('የክፍያ ዘዴ', 'Payment Method', method)),
                                const SizedBox(width: 12),
                                Expanded(child: field('ሁኔታ', 'Status', paidOff ? 'PAID' : (paid > 0 ? 'PARTIALLY PAID' : 'UNPAID'))),
                              ],
                            ),
                            if (items.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text('Invoice Items', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: ink)),
                              const SizedBox(height: 3),
                              ...items.map((it) => Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 2),
                                    child: Row(
                                      children: [
                                        Expanded(child: Text((it['description'] ?? it['feeCategory'] ?? 'Fee').toString(), style: TextStyle(fontSize: 10, color: ink))),
                                        Text('${_money(it['amount'])} Birr', style: TextStyle(fontFamily: 'monospace', fontSize: 10, fontWeight: FontWeight.w800, color: ink)),
                                      ],
                                    ),
                                  )),
                            ],
                          ],
                        ),
                      ),
                    ),
                    Container(width: 1, color: hairline.withValues(alpha: 0.7)),
                    Expanded(
                      flex: 11,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Payment Breakdown — All Students Paid', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: ink)),
                            const SizedBox(height: 5),
                            if (students.isNotEmpty)
                              ...students.map((st) {
                                final stMonths = asListOfMaps(st['months']);
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(child: Text('${st['studentName'] ?? 'Student'}${(st['className'] ?? '').toString().isNotEmpty ? ' (${st['className']})' : ''}', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w900, color: ink))),
                                          Text('${_money(st['subtotal'])} Birr', style: TextStyle(fontFamily: 'monospace', fontSize: 10.5, fontWeight: FontWeight.w900, color: ink)),
                                        ],
                                      ),
                                      ...stMonths.map((mm) => Padding(
                                            padding: const EdgeInsets.only(left: 8, top: 2),
                                            child: Row(
                                              children: [
                                                Expanded(child: Text('• ${mm['month'] ?? 'Month'}  ·  ${mm['invoiceNumber'] ?? ''}', style: TextStyle(fontSize: 9, color: inkSoft))),
                                                Text('${_money(mm['amount'])} Birr', style: TextStyle(fontFamily: 'monospace', fontSize: 9, color: inkSoft)),
                                              ],
                                            ),
                                          )),
                                    ],
                                  ),
                                );
                              })
                            else
                              Text('$studentName ($className) — $month', style: TextStyle(fontSize: 10.5, color: ink)),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              decoration: BoxDecoration(color: paperLight, border: Border.all(color: hairline), borderRadius: BorderRadius.circular(2)),
                              child: Row(
                                children: [
                                  Expanded(child: fig('Payment Total', displayAmount, green)),
                                  Expanded(child: fig('Invoices Total', invoiceTotal, ink)),
                                  Expanded(child: fig(balance <= 0.009 ? 'Invoice Balance ✓' : 'Invoice Balance', balance, balance > 0.009 ? const Color(0xFFB00020) : green)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // ---------- AMOUNT IN WORDS & FIGURES AT THE END ----------
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  decoration: BoxDecoration(color: paperLight.withValues(alpha: 0.7), border: Border(top: BorderSide(color: hairline), bottom: BorderSide(color: hairline))),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        flex: 13,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            labelPair('በአጻጻፍ', 'Amount in Words'),
                            const SizedBox(height: 2),
                            Text(_amountInWords(displayAmount), style: TextStyle(fontFamily: 'serif', fontSize: 13.5, fontWeight: FontWeight.w800, color: maroonDark)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 20),
                      Expanded(
                        flex: 7,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            labelPair('በፊደል', 'Payment in Figures'),
                            const SizedBox(height: 2),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                              decoration: BoxDecoration(color: paper, border: Border.all(color: hairline), borderRadius: BorderRadius.circular(2)),
                              child: Text('${_money(displayAmount)} Birr', style: TextStyle(fontFamily: 'monospace', fontSize: 17, fontWeight: FontWeight.w900, color: maroonDark)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    SizedBox(
                      width: 220,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Finance Office', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: ink)),
                          Divider(color: hairline, height: 10),
                          Text('Cashier\'s Name & Sign', style: TextStyle(fontSize: 8.5, color: inkSoft)),
                        ],
                      ),
                    ),
                    const Spacer(),
                    if (due.isNotEmpty) Text('Due Date: $due', style: TextStyle(fontSize: 9, color: inkSoft)),
                  ],
                ),
                const SizedBox(height: 8),
                Container(height: 1, color: hairline),
                const SizedBox(height: 5),
                Text(
                  kHadraawi
                      ? 'HADRAAWI Academy - School Management System  -  Jigjiga, Ethiopia  -  Invoice ID: ${rec['invoiceRefCode'] ?? inv['invoiceRefCode'] ?? invNo}'
                      : (kNoble
                          ? 'Noble Academy - School Management System  -  +251933259453  -  +251915705880  -  Invoice ID: ${rec['invoiceRefCode'] ?? inv['invoiceRefCode'] ?? invNo}'
                          : '${appSchoolLine}  -  Jigjiga, Ethiopia  -  Invoice ID: ${rec['invoiceRefCode'] ?? inv['invoiceRefCode'] ?? invNo}'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 8.5, color: inkSoft),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
