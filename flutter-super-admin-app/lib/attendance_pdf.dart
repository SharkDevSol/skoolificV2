import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import 'ui.dart';

final _teal = PdfColor.fromInt(0xFF0E6B7A);
final _gold = PdfColor.fromInt(0xFFB8860B);
final _red = PdfColor.fromInt(0xFFB21E23);
final _ink = PdfColor.fromInt(0xFF1E293B);

/// Attendance detail + mark-list completion report shared as a PDF.
Future<void> exportAttendancePdf({
  required Map<String, dynamic> attendance,
  Map<String, dynamic>? marks,
  required String branchLabel,
  required String periodLabel,
}) async {
  final doc = pw.Document(title: 'Attendance and Mark List Report');
  final now = DateTime.now();
  final stamp =
      '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';

  pw.TextStyle st(double size, {bool bold = false, PdfColor? color}) =>
      pw.TextStyle(
        fontSize: size,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        color: color ?? _ink,
      );

  pw.Widget section(String title) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 14, bottom: 6),
        child: pw.Text(title, style: st(11, bold: true, color: _teal)),
      );

  pw.Widget table(List<String> headers, List<List<String>> data) =>
      pw.TableHelper.fromTextArray(
        headers: headers,
        data: data,
        border: pw.TableBorder.all(
          color: PdfColor.fromInt(0xFFD9D9D9),
          width: 0.5,
        ),
        headerDecoration: pw.BoxDecoration(color: _teal),
        headerStyle: pw.TextStyle(
          fontSize: 7,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.white,
        ),
        cellStyle: st(7),
        cellPadding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 3),
        oddRowDecoration: pw.BoxDecoration(
          color: PdfColor.fromInt(0xFFF4FAFB),
        ),
      );

  final branches = activeBranches(attendance);
  final markBranches = marks == null ? <Map<String, dynamic>>[] : mapList(marks['byBranch']);

  List<pw.Widget> unmarkedSection(Map<String, dynamic> b) {
    final rows = <List<String>>[];
    for (final c in mapList(b['classes'])) {
      for (final s in mapList(c['unmarkedStudents'])) {
        rows.add([
          '${c['className'] ?? ''}',
          '${c['teacher'] ?? 'Not assigned'}',
          '${s['name'] ?? ''}',
          '${s['reason'] ?? ''}',
        ]);
      }
    }
    if (rows.isEmpty) return const [];
    return [
      if (rows.isNotEmpty) ...[
        pw.Text(
          'Unmarked students',
          style: pw.TextStyle(
            fontSize: 8,
            fontWeight: pw.FontWeight.bold,
            color: _red,
          ),
        ),
        pw.SizedBox(height: 3),
        pw.TableHelper.fromTextArray(
          headers: const ['Class', 'Teacher', 'Student', 'Reason'],
          data: rows.take(220).toList(),
          border: pw.TableBorder.all(
            color: PdfColor.fromInt(0xFFD9D9D9),
            width: 0.5,
          ),
          headerDecoration: pw.BoxDecoration(color: _red),
          headerStyle: pw.TextStyle(
            fontSize: 7,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.white,
          ),
          cellStyle: pw.TextStyle(fontSize: 7, color: _ink),
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 3),
        ),
        if (rows.length > 220)
          pw.Text(
            '... ${rows.length - 220} more unmarked rows omitted',
            style: pw.TextStyle(fontSize: 6.5, color: _red),
          ),
      ],
    ];
  }

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.fromLTRB(28, 28, 28, 26),
      header: (ctx) => pw.Container(
        margin: const pw.EdgeInsets.only(bottom: 10),
        padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: pw.BoxDecoration(
          color: _teal,
          border: pw.Border(bottom: pw.BorderSide(color: _gold, width: 2.5)),
        ),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'ATTENDANCE & MARK-LIST REPORT',
                    style: pw.TextStyle(
                      fontSize: 15,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.white,
                    ),
                  ),
                  pw.SizedBox(height: 3),
                  pw.Text(
                    '$branchLabel · $periodLabel',
                    style: pw.TextStyle(fontSize: 8, color: PdfColors.white),
                  ),
                ],
              ),
            ),
            pw.Text(
              'Generated ${now.day}/${now.month}/${now.year}',
              style: pw.TextStyle(fontSize: 7, color: PdfColors.white),
            ),
          ],
        ),
      ),
      footer: (ctx) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          'Page ${ctx.pageNumber} of ${ctx.pagesCount}',
          style: st(6.5, color: PdfColor.fromInt(0xFF6B7280)),
        ),
      ),
      build: (ctx) => [
        section('1. Attendance Summary'),
        table(
          [
            'Branch',
            'Classes',
            'Present',
            'Absent',
            'Late',
            'Permission',
            'Total Marked',
            'Rate',
          ],
          [
            for (final b in branches)
              [
                '${b['branchName'] ?? b['branchCode'] ?? ''}',
                '${mapList(b['classes']).length}',
                fmt(b['present']),
                fmt(b['absent']),
                fmt(b['late']),
                fmt(b['permission']),
                fmt(b['total']),
                '${b['rate'] ?? 0}%',
              ],
            [
              'GRAND TOTAL',
              '${branches.fold<int>(0, (s, b) => s + mapList(b['classes']).length)}',
              fmt(attendance['grandPresent']),
              fmt(attendance['grandAbsent']),
              fmt(attendance['grandLate']),
              fmt(attendance['grandPermission']),
              fmt(attendance['grandTotal']),
              '${attendance['grandRate'] ?? 0}%',
            ],
          ],
        ),
        section('2. Class, Teacher and Unmarked Students'),
        for (final b in branches) ...[
          pw.Text(
            '${b['branchName'] ?? b['branchCode'] ?? ''}',
            style: st(9, bold: true, color: _teal),
          ),
          pw.SizedBox(height: 3),
          table(
            [
              'Class',
              'Teacher',
              'Students',
              'Marked',
              'Unmarked',
              'Status',
              'P',
              'A',
              'L',
              'Perm',
            ],
            [
              for (final c in mapList(b['classes']))
                [
                  '${c['className'] ?? ''}',
                  '${c['teacher'] ?? 'Not assigned'}',
                  fmt(c['students']),
                  fmt(c['marked']),
                  fmt(c['unmarked']),
                  '${c['status'] ?? ''}',
                  fmt(c['present']),
                  fmt(c['absent']),
                  fmt(c['late']),
                  fmt(c['permission']),
                ],
            ],
          ),
          pw.SizedBox(height: 6),
          ...unmarkedSection(b),
        ],
        if (markBranches.isNotEmpty) ...[
          section('3. Mark-list Completion and Teacher Assignment'),
          for (final b in markBranches) ...[
            pw.Text(
              '${b['branchName'] ?? b['branchCode'] ?? ''}',
              style: st(9, bold: true, color: _teal),
            ),
            pw.SizedBox(height: 3),
            table(
              [
                'Class',
                'Subject',
                'Teacher',
                'Students',
                'Marked',
                'Unmarked',
                'Status',
              ],
              [
                for (final m in mapList(b['markLists']))
                  [
                    '${m['className'] ?? ''}',
                    '${m['subject'] ?? ''}',
                    '${m['teacher'] ?? 'Not assigned'}',
                    fmt(m['students']),
                    fmt(m['marked']),
                    fmt(m['unmarked']),
                    '${m['status'] ?? ''}',
                  ],
              ],
            ),
            pw.SizedBox(height: 8),
          ],
        ],
      ],
    ),
  );

  final dir = await getApplicationDocumentsDirectory();
  final file = File(
    '${dir.path}/attendance_marklist_${stamp}.pdf',
  );
  await file.writeAsBytes(await doc.save());
  await Share.shareXFiles([XFile(file.path)]);
}
