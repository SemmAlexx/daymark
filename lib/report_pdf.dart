import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'domain.dart';
import 'repository.dart';

Future<Uint8List> reportFile(
  DaymarkRepository repository,
  VisitReport report,
  String format,
) async {
  final cached = await repository.cachedExport(report.id, format);
  if (cached != null) return cached;
  Uint8List bytes;
  if (format == 'json') {
    bytes = Uint8List.fromList(
      utf8.encode(
        const JsonEncoder.withIndent(
          '  ',
        ).convert({'payload': report.payload, 'sha256': report.hash}),
      ),
    );
  } else {
    final font = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Roboto-Regular.ttf'),
    );
    final bold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Roboto-Bold.ttf'),
    );
    final doc = pw.Document(
      title: 'Daymark service visit — ${report.payload['site']}',
      author: 'Daymark operator',
      creator: 'Daymark 1.0',
      producer: 'Daymark / dart_pdf',
      theme: pw.ThemeData.withFont(base: font, bold: bold),
    );
    final ink = PdfColor.fromHex('#1A2942'),
        blue = PdfColor.fromHex('#365CF5'),
        light = PdfColor.fromHex('#EEF1FA');
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(38),
        footer: (context) => pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'DAYMARK · Operator-recorded service visit',
              style: const pw.TextStyle(fontSize: 8),
            ),
            pw.Text(
              '${context.pageNumber} / ${context.pagesCount}',
              style: const pw.TextStyle(fontSize: 8),
            ),
          ],
        ),
        build: (context) => [
          pw.Text(
            'DAYMARK / VISIT REPORT',
            style: pw.TextStyle(
              color: blue,
              fontSize: 10,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
          pw.SizedBox(height: 20),
          pw.Text(
            report.payload['site'] as String,
            style: pw.TextStyle(
              fontSize: 30,
              color: ink,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
          pw.SizedBox(height: 10),
          pw.Text(
            'Visit date ${report.payload['date']}  •  Report revision ${report.revision}',
            style: const pw.TextStyle(fontSize: 11),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            'Contact: ${(report.payload['contact'] as String).isEmpty ? 'Not recorded' : report.payload['contact']}',
            style: const pw.TextStyle(fontSize: 11),
          ),
          pw.SizedBox(height: 22),
          pw.Container(
            padding: const pw.EdgeInsets.all(14),
            color: light,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'VISIT SUMMARY',
                  style: pw.TextStyle(
                    fontSize: 9,
                    fontWeight: pw.FontWeight.bold,
                    color: blue,
                  ),
                ),
                pw.SizedBox(height: 8),
                pw.Text(
                  report.payload['summary'] as String,
                  style: const pw.TextStyle(fontSize: 11, lineSpacing: 4),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 24),
          for (final check in report.payload['checks'] as List) ...[
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Text(
                    checkTitles[check['id']]!,
                    style: pw.TextStyle(
                      fontSize: 12,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ),
                pw.Text(
                  outcomeNames[check['outcome']]!,
                  style: pw.TextStyle(fontSize: 10, color: blue),
                ),
              ],
            ),
            if ((check['note'] as String).isNotEmpty)
              pw.Padding(
                padding: const pw.EdgeInsets.only(top: 7),
                child: pw.Text(
                  check['note'] as String,
                  style: const pw.TextStyle(fontSize: 10, lineSpacing: 3),
                ),
              ),
            pw.Divider(color: PdfColors.grey300, height: 24),
          ],
          pw.SizedBox(height: 12),
          pw.Text(
            'Completed ${report.payload['completedAt']}\nReport ${report.id}\nSHA-256 ${report.hash}',
            style: const pw.TextStyle(fontSize: 8, lineSpacing: 4),
          ),
          pw.SizedBox(height: 12),
          pw.Text(
            'A record of the operator’s observations. This is not a compliance, engineering or safety certificate. Original completed reports are immutable; corrections create a separate revision.',
            style: const pw.TextStyle(fontSize: 8, lineSpacing: 3),
          ),
        ],
      ),
    );
    bytes = await doc.save();
  }
  return repository.readOnly
      ? bytes
      : repository.keepExport(report.id, format, bytes);
}
