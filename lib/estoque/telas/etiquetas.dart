import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/models.dart';
import '../util/qr.dart';
import '../util/quantidade.dart';

export '../util/qr.dart' show qrDoMaterial;

/// Papel da etiqueta.
enum FormatoEtiqueta {
  /// Folha A4 de etiqueta adesiva comum: 3 × 7 de 63,5 × 38,1 mm
  /// (Pimaco A4363 / Avery L7160).
  a4('Folha A4 (Pimaco A4363, 21 por folha)'),

  /// Rolo de impressora térmica (Zebra, Elgin, Argox…): 50 × 30 mm.
  termica50x30('Rolo térmico 50 × 30 mm'),

  /// Rolo térmico maior, bom pra prateleira alta: 100 × 50 mm.
  termica100x50('Rolo térmico 100 × 50 mm');

  const FormatoEtiqueta(this.rotulo);
  final String rotulo;
}

const _mm = PdfPageFormat.mm;

Future<Uint8List> pdfEtiquetas(List<MaterialEstoque> materiais, {FormatoEtiqueta formato = FormatoEtiqueta.a4}) async {
  final doc = pw.Document(title: 'Etiquetas Dellalio');
  switch (formato) {
    case FormatoEtiqueta.a4:
      const larg = 63.5 * _mm, alt = 38.1 * _mm;
      const margemTopo = 15.15 * _mm, margemLado = 7.2 * _mm, vao = 2.5 * _mm;
      const porFolha = 21;
      for (var inicio = 0; inicio < materiais.length; inicio += porFolha) {
        final pagina = materiais.skip(inicio).take(porFolha).toList();
        doc.addPage(pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Stack(children: [
            for (final (i, m) in pagina.indexed)
              pw.Positioned(
                left: margemLado + (i % 3) * (larg + vao),
                top: margemTopo + (i ~/ 3) * alt,
                child: pw.SizedBox(width: larg, height: alt, child: _etiqueta(m, qr: 28, nome: 9.5, local: 11)),
              ),
          ]),
        ));
      }
    case FormatoEtiqueta.termica50x30:
      for (final m in materiais) {
        doc.addPage(pw.Page(
          pageFormat: const PdfPageFormat(50 * _mm, 30 * _mm),
          margin: pw.EdgeInsets.zero,
          build: (_) => _etiqueta(m, qr: 24, nome: 7.5, local: 9, margem: 2),
        ));
      }
    case FormatoEtiqueta.termica100x50:
      for (final m in materiais) {
        doc.addPage(pw.Page(
          pageFormat: const PdfPageFormat(100 * _mm, 50 * _mm),
          margin: pw.EdgeInsets.zero,
          build: (_) => _etiqueta(m, qr: 42, nome: 13, local: 16, margem: 4),
        ));
      }
  }
  return doc.save();
}

pw.Widget _etiqueta(MaterialEstoque m, {required double qr, required double nome, required double local, double margem = 3}) {
  final detalhes = [
    if (m.espessuraMm != null) '${fmtNumero(m.espessuraMm!)} mm',
    m.categoria.rotulo,
    ?m.refFornecedor,
  ].join(' · ');
  return pw.Padding(
    padding: pw.EdgeInsets.all(margem * _mm),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.BarcodeWidget(
          barcode: pw.Barcode.qrCode(),
          data: qrDoMaterial(m.id),
          width: qr * _mm,
          height: qr * _mm,
        ),
        pw.SizedBox(width: margem * _mm),
        pw.Expanded(
          child: pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.center,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(m.nome, maxLines: 3, style: pw.TextStyle(fontSize: nome, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 2),
              pw.Text(detalhes, maxLines: 2, style: pw.TextStyle(fontSize: nome * 0.74, color: PdfColors.grey700)),
              if (m.local != null) ...[
                pw.SizedBox(height: 3),
                pw.Text(m.local!, maxLines: 1, style: pw.TextStyle(fontSize: local, fontWeight: pw.FontWeight.bold)),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

/// Abre a impressão (com pré-visualização do sistema).
Future<void> imprimirEtiquetas(List<MaterialEstoque> materiais, {FormatoEtiqueta formato = FormatoEtiqueta.a4}) => Printing.layoutPdf(
  name: 'Etiquetas Dellalio',
  format: switch (formato) {
    FormatoEtiqueta.a4 => PdfPageFormat.a4,
    FormatoEtiqueta.termica50x30 => const PdfPageFormat(50 * _mm, 30 * _mm),
    FormatoEtiqueta.termica100x50 => const PdfPageFormat(100 * _mm, 50 * _mm),
  },
  onLayout: (_) => pdfEtiquetas(materiais, formato: formato),
);
