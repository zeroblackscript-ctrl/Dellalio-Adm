import 'package:cloud_firestore/cloud_firestore.dart';

import 'enums.dart';
import 'leitura.dart';
import 'lista_corte.dart';

/// Onde o cliente está na sequência da CNC.
enum SituacaoCorte {
  fila('Na fila'),
  cortando('Cortando'),
  cortado('Cortado');

  const SituacaoCorte(this.rotulo);
  final String rotulo;

  static SituacaoCorte fromName(String? nome) =>
      values.where((v) => v.name == nome).firstOrNull ?? SituacaoCorte.fila;
}

/// Documento de `sequencia_corte/{id}`: um cliente na fila da CNC router.
/// Pode apontar para uma ou mais listas de corte (ambientes do mesmo
/// cliente); ao concluir, as listas ligadas recebem a baixa.
class ItemSequencia {
  final String id;
  final String clienteNome;

  /// "Cozinha e dormitório". Opcional.
  final String? projetoNome;

  /// Listas de corte do DinaBox ligadas a este cliente.
  final List<String> listaIds;

  /// Posição na fila (menor = corta antes). Renumerada a cada reordenação.
  final double ordem;
  final SituacaoCorte situacao;

  /// Data combinada de entrega/montagem, para priorizar.
  final DateTime? prazo;
  final String? observacao;
  final bool urgente;
  final DateTime? criadoEm;
  final DateTime? iniciadoEm;
  final DateTime? cortadoEm;
  final String? cortadoPor;

  const ItemSequencia({
    required this.id,
    required this.clienteNome,
    this.projetoNome,
    this.listaIds = const [],
    this.ordem = 0,
    this.situacao = SituacaoCorte.fila,
    this.prazo,
    this.observacao,
    this.urgente = false,
    this.criadoEm,
    this.iniciadoEm,
    this.cortadoEm,
    this.cortadoPor,
  });

  bool get aberto => situacao != SituacaoCorte.cortado;

  /// "Rodrigues · Cozinha".
  String get titulo => [clienteNome, ?projetoNome].join(' · ');

  /// Dias até o prazo (negativo = atrasado). Nulo sem prazo.
  int? diasParaPrazo([DateTime? hoje]) {
    if (prazo == null) return null;
    final h = hoje ?? DateTime.now();
    final d0 = DateTime(h.year, h.month, h.day);
    final p = DateTime(prazo!.year, prazo!.month, prazo!.day);
    return p.difference(d0).inDays;
  }

  factory ItemSequencia.fromMap(String id, Map<String, dynamic> d) => ItemSequencia(
    id: id,
    clienteNome: lerTexto(d['clienteNome']) ?? '(sem nome)',
    projetoNome: lerTexto(d['projetoNome']),
    listaIds: lerListaTexto(d['listaIds']),
    ordem: lerNum(d['ordem']),
    situacao: SituacaoCorte.fromName(d['situacao'] as String?),
    prazo: lerData(d['prazo']),
    observacao: lerTexto(d['observacao']),
    urgente: d['urgente'] == true,
    criadoEm: lerData(d['criadoEm']),
    iniciadoEm: lerData(d['iniciadoEm']),
    cortadoEm: lerData(d['cortadoEm']),
    cortadoPor: lerTexto(d['cortadoPor']),
  );

  factory ItemSequencia.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) =>
      ItemSequencia.fromMap(doc.id, doc.data() ?? const {});

  /// Ordem da fila: cortando primeiro, depois a ordem escolhida (urgente é
  /// só destaque: quem decide a posição é o gerente).
  static int comparar(ItemSequencia a, ItemSequencia b) {
    int peso(ItemSequencia i) => switch (i.situacao) {
      SituacaoCorte.cortando => 0,
      SituacaoCorte.fila => 1,
      SituacaoCorte.cortado => 2,
    };
    final p = peso(a).compareTo(peso(b));
    if (p != 0) return p;
    if (a.situacao == SituacaoCorte.cortado) {
      // Cortados: mais recente primeiro.
      final da = a.cortadoEm, dbb = b.cortadoEm;
      if (da == null && dbb == null) return 0;
      if (da == null) return -1;
      if (dbb == null) return 1;
      return dbb.compareTo(da);
    }
    return a.ordem.compareTo(b.ordem);
  }
}

/// Como está o material de um cliente da sequência (pelas listas ligadas).
enum ProntidaoCorte {
  semLista('Sem lista'),
  conferir('Conferir lista'),
  aguardandoCompra('Falta material'),
  pronto('Material pronto'),
  baixado('Listas baixadas');

  const ProntidaoCorte(this.rotulo);
  final String rotulo;

  /// [ativas]: listas que ainda seguram material (as que não estão aqui já
  /// foram cortadas ou canceladas).
  static ProntidaoCorte de(ItemSequencia s, Map<String, ListaCorte> ativas) {
    if (s.listaIds.isEmpty) return semLista;
    final ligadas = s.listaIds.map((id) => ativas[id]).whereType<ListaCorte>().toList();
    if (ligadas.isEmpty) return baixado;
    if (ligadas.any((l) => l.status == StatusLista.aguardandoCompra || l.resumo.falta > 0)) return aguardandoCompra;
    if (ligadas.any((l) => l.status == StatusLista.lida || l.resumo.confirmar > 0)) return conferir;
    return pronto;
  }
}
