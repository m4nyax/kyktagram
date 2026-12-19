import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:salya_core/salya_core.dart';

/// V3.2: Ahmet Bican Erkek KYK — Haftalık Yurt Raporu Kurumsal A4 PDF Üretici (Çevrimdışı Türkçe Fontlu)
Future<void> exportIdareWeeklyReportPdf({
  required SalyaApiClient api,
  required Map<String, dynamic> report,
}) async {
  final regularData = await rootBundle.load('assets/fonts/DejaVuSans.ttf');
  final boldData = await rootBundle.load('assets/fonts/DejaVuSans-Bold.ttf');
  final fontRegular = pw.Font.ttf(regularData);
  final fontBold = pw.Font.ttf(boldData);

  List<dynamic> abuseItems = [];
  try {
    final ab = await api.get('/api/v1/idare/laundry/abuse-logs');
    abuseItems = (ab['items'] as List?) ?? [];
  } catch (_) {}

  final menu = (report['menu'] as Map?) ?? {};
  final tickets = (report['tickets'] as Map?) ?? {};
  final laundry = (report['laundry'] as Map?) ?? {};
  final nowTr = DateTime.now().toUtc().add(const Duration(hours: 3));
  final dateStr =
      '${nowTr.day.toString().padLeft(2, '0')}.${nowTr.month.toString().padLeft(2, '0')}.${nowTr.year} ${nowTr.hour.toString().padLeft(2, '0')}:${nowTr.minute.toString().padLeft(2, '0')}';

  final doc = pw.Document(
    theme: pw.ThemeData.withFont(base: fontRegular, bold: fontBold),
  );

  pw.Widget kpiBox(String title, String val, String sub) {
    return pw.Expanded(
      child: pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: PdfColors.black, width: 0.9),
          borderRadius: pw.BorderRadius.circular(6),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(title, style: pw.TextStyle(fontSize: 8.5, color: PdfColors.grey700)),
            pw.SizedBox(height: 4),
            pw.Text(val, style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 2),
            pw.Text(sub, style: pw.TextStyle(fontSize: 8, color: PdfColors.grey800)),
          ],
        ),
      ),
    );
  }

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      build: (ctx) => [
        pw.Container(
          padding: const pw.EdgeInsets.only(bottom: 10),
          decoration: const pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: PdfColors.black, width: 1.8)),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'AHMET BİCAN ERKEK KYK',
                    style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    'Haftalık Yurt Yönetim Raporu (Son 7 Gün)',
                    style: const pw.TextStyle(fontSize: 10.5, color: PdfColors.grey800),
                  ),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text('Oluşturulma Tarihi', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
                  pw.Text(dateStr, style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold)),
                ],
              ),
            ],
          ),
        ),
        pw.SizedBox(height: 16),
        pw.Row(
          children: [
            kpiBox(
              'MENÜ MEMNUNİYETİ',
              '${menu['avgRating'] ?? 0} / 5',
              '${menu['ratingCount'] ?? 0} oy · ${menu['commentCount'] ?? 0} yorum',
            ),
            pw.SizedBox(width: 8),
            kpiBox(
              'ARIZA & TALEPLER',
              '${tickets['OPEN'] ?? 0} Açık',
              '${tickets['IN_PROGRESS'] ?? 0} işlemde · ${tickets['RESOLVED'] ?? 0} çözüldü',
            ),
            pw.SizedBox(width: 8),
            kpiBox(
              'ÇAMAŞIRHANE',
              '${laundry['totalBookings'] ?? 0} Randevu',
              '${laundry['noShows'] ?? 0} gelmedi · ${laundry['abuseLogs'] ?? 0} usulsüzlük',
            ),
            pw.SizedBox(width: 8),
            kpiBox(
              'YURT TOPLULUĞU',
              '${report['totalStudents'] ?? 0} Öğrenci',
              '${report['activePolls'] ?? 0} aktif anket',
            ),
          ],
        ),
        pw.SizedBox(height: 20),
        pw.Text(
          'Çamaşırhane Usulsüzlük & Denetim Kayıtları (Son 15)',
          style: pw.TextStyle(fontSize: 11.5, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 8),
        if (abuseItems.isEmpty)
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey400),
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.Text('Son günlerde kayıtlı usulsüzlük bulunmamaktadır.', style: const pw.TextStyle(fontSize: 9.5)),
          )
        else
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.black),
            cellStyle: const pw.TextStyle(fontSize: 8.5),
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            headers: const ['Öğrenci', 'Oda / Yatak', 'Sebep', 'Bildiren', 'Tarih'],
            data: abuseItems.take(15).map((raw) {
              final x = raw as Map<String, dynamic>;
              final dt = '${x['created_at'] ?? ''}';
              return [
                '${x['display_name'] ?? x['username'] ?? '-'}',
                '${x['block_room'] ?? '-'}',
                '${x['reason'] ?? '-'}',
                '${x['staff_name'] ?? 'Sistem'}',
                dt.length >= 16 ? dt.substring(0, 16).replaceAll('T', ' ') : dt,
              ];
            }).toList(),
          ),
        pw.SizedBox(height: 36),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Container(
              width: 210,
              padding: const pw.EdgeInsets.only(top: 6),
              decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: PdfColors.black))),
              child: pw.Column(
                children: [
                  pw.Text('Hazırlayan / Yurt İdare Personeli', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
                  pw.Text('Ad Soyad · İmza', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
                ],
              ),
            ),
            pw.Container(
              width: 210,
              padding: const pw.EdgeInsets.only(top: 6),
              decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: PdfColors.black))),
              child: pw.Column(
                children: [
                  pw.Text('Onaylayan / Yurt Müdürü', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
                  pw.Text('Ad Soyad · İmza', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 18),
        pw.Center(
          child: pw.Text(
            'Salyasümükoğulları Studio · KYKTagram Ekosistemi v3.2.0 Resmi Özet Çıktısı',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
          ),
        ),
      ],
    ),
  );

  final fileName = 'Ahmet_Bican_KYK_Haftalik_Rapor_${nowTr.year}${nowTr.month.toString().padLeft(2, '0')}${nowTr.day.toString().padLeft(2, '0')}.pdf';
  await Printing.layoutPdf(
    name: fileName,
    onLayout: (_) async => doc.save(),
  );
}
