import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/leitura.dart';
import '../models/models.dart';
import '../util/normalizar.dart';
import 'lista_service.dart';
import 'responsavel.dart';

class SequenciaException implements Exception {
  final String mensagem;
  const SequenciaException(this.mensagem);
  @override
  String toString() => mensagem;
}

/// Sequência de clientes da CNC router (`sequencia_corte`). A máquina já
/// sabe o que cortar em cada chapa; aqui fica **em que ordem** os clientes
/// entram nela. Concluir dá baixa nas listas de corte ligadas.
class SequenciaService {
  SequenciaService({FirebaseFirestore? db}) : _db = db ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  /// Trocável nos testes/prévia (Firestore falso).
  static SequenciaService instancia = SequenciaService();

  CollectionReference<Map<String, dynamic>> get _col => _db.collection('sequencia_corte');

  Future<List<ItemSequencia>> _abertos() async {
    final s = await _col.where('situacao', whereIn: [SituacaoCorte.fila.name, SituacaoCorte.cortando.name]).get();
    return s.docs.map(ItemSequencia.fromFirestore).toList()..sort(ItemSequencia.comparar);
  }

  /// Cliente novo no fim da fila (ou no começo, com [noInicio]).
  Future<String> adicionar({
    required String clienteNome,
    String? projetoNome,
    List<String> listaIds = const [],
    DateTime? prazo,
    String? observacao,
    bool urgente = false,
    bool noInicio = false,
  }) async {
    String? t(String? s) => s == null || s.trim().isEmpty ? null : s.trim();
    final nome = t(clienteNome);
    if (nome == null) throw const SequenciaException('Escreva o nome do cliente.');
    final abertos = await _abertos();
    final fila = abertos.where((i) => i.situacao == SituacaoCorte.fila).toList();
    final ordem = fila.isEmpty
        ? 0.0
        : noInicio
        ? fila.first.ordem - 1
        : fila.map((i) => i.ordem).reduce((a, b) => a > b ? a : b) + 1;
    final ref = _col.doc();
    await ref.set(semNulos({
      'clienteNome': nome,
      'projetoNome': t(projetoNome),
      'listaIds': listaIds,
      'ordem': ordem,
      'situacao': SituacaoCorte.fila.name,
      'prazo': prazo == null ? null : Timestamp.fromDate(prazo),
      'observacao': t(observacao),
      'urgente': urgente,
      'criadoEm': FieldValue.serverTimestamp(),
    }));
    return ref.id;
  }

  /// Lista do DinaBox entra na fila: junta com o mesmo cliente se ele já
  /// estiver esperando, senão vira um cliente novo no fim.
  Future<String> adicionarLista(ListaCorte l) async {
    final cliente = l.clienteNome ?? l.projetoNome ?? l.arquivoNome;
    final abertos = await _abertos();
    final mesmo = abertos.where((i) => normalizar(i.clienteNome) == normalizar(cliente)).firstOrNull;
    if (mesmo != null) {
      if (!mesmo.listaIds.contains(l.id)) {
        await _col.doc(mesmo.id).update({'listaIds': FieldValue.arrayUnion([l.id])});
      }
      return mesmo.id;
    }
    return adicionar(clienteNome: cliente, projetoNome: l.clienteNome == null ? null : l.projetoNome, listaIds: [l.id]);
  }

  Future<void> editar(
    String id, {
    required String clienteNome,
    String? projetoNome,
    DateTime? prazo,
    String? observacao,
    bool urgente = false,
    List<String>? listaIds,
  }) async {
    String? t(String? s) => s == null || s.trim().isEmpty ? null : s.trim();
    final nome = t(clienteNome);
    if (nome == null) throw const SequenciaException('Escreva o nome do cliente.');
    await _col.doc(id).update({
      'clienteNome': nome,
      'projetoNome': t(projetoNome),
      'prazo': prazo == null ? null : Timestamp.fromDate(prazo),
      'observacao': t(observacao),
      'urgente': urgente,
      'listaIds': ?listaIds,
    });
  }

  /// Grava a fila na ordem de [ids] (o que veio do arrastar). Só mexe em
  /// quem está na fila; "cortando" fica no topo de qualquer jeito.
  Future<void> reordenar(List<String> ids) async {
    final batch = _db.batch();
    for (final (i, id) in ids.indexed) {
      batch.update(_col.doc(id), {'ordem': i.toDouble()});
    }
    await batch.commit();
  }

  /// Sobe ([delta] < 0) ou desce uma posição.
  Future<void> mover(String id, int delta) async {
    final fila = (await _abertos()).where((i) => i.situacao == SituacaoCorte.fila).map((i) => i.id).toList();
    final de = fila.indexOf(id);
    if (de < 0) return;
    final para = (de + delta).clamp(0, fila.length - 1);
    if (para == de) return;
    fila.insert(para, fila.removeAt(de));
    await reordenar(fila);
  }

  /// Vai pra máquina. Pode haver mais de um cortando (ex.: duas cores).
  Future<void> iniciar(String id) => _col.doc(id).update({
    'situacao': SituacaoCorte.cortando.name,
    'iniciadoEm': FieldValue.serverTimestamp(),
  });

  /// Saiu da máquina sem terminar: volta pro começo da fila.
  Future<void> voltarParaFila(String id) async {
    final fila = (await _abertos()).where((i) => i.situacao == SituacaoCorte.fila).toList();
    final ordem = fila.isEmpty ? 0.0 : fila.first.ordem - 1;
    await _col.doc(id).update({'situacao': SituacaoCorte.fila.name, 'ordem': ordem, 'iniciadoEm': null});
  }

  /// Cortado: baixa nas listas ligadas que ainda seguram material e marca o
  /// cliente como concluído. [compradoPorFora] vale para as faltas.
  Future<void> concluir(String id, {bool compradoPorFora = false, ListaService? listas}) async {
    final snap = await _col.doc(id).get();
    if (!snap.exists) throw const SequenciaException('Cliente não está mais na sequência.');
    final item = ItemSequencia.fromFirestore(snap);
    final servico = listas ?? ListaService(db: _db);
    for (final listaId in item.listaIds) {
      await servico.marcarCortada(listaId, compradoPorFora: compradoPorFora, atualizarSequencia: false);
    }
    final resp = await Responsavel.atual(db: _db);
    await _col.doc(id).update({
      'situacao': SituacaoCorte.cortado.name,
      'cortadoEm': FieldValue.serverTimestamp(),
      'cortadoPor': resp.nome,
    });
  }

  /// Desfaz um "cortado" marcado por engano (a baixa das listas fica: essa
  /// se corrige pelo estoque).
  Future<void> reabrir(String id) async {
    final fila = (await _abertos()).where((i) => i.situacao == SituacaoCorte.fila).toList();
    final ordem = fila.isEmpty ? 0.0 : fila.first.ordem - 1;
    await _col.doc(id).update({'situacao': SituacaoCorte.fila.name, 'ordem': ordem, 'cortadoEm': null, 'cortadoPor': null});
  }

  /// Tira da sequência (não mexe nas listas).
  Future<void> remover(String id) => _col.doc(id).delete();

  /// Chamado quando uma lista é cortada fora da sequência (aba Projetos):
  /// se todas as listas do cliente já saíram, ele sai da fila também.
  Future<void> listaCortada(String listaId) async {
    final s = await _col.where('listaIds', arrayContains: listaId).get();
    for (final doc in s.docs) {
      final item = ItemSequencia.fromFirestore(doc);
      if (!item.aberto) continue;
      var todas = true;
      for (final outra in item.listaIds) {
        if (outra == listaId) continue;
        final l = await _db.collection('listas_corte').doc(outra).get();
        final st = StatusLista.fromName(l.data()?['status'] as String?);
        if (l.exists && st != StatusLista.cortada && st != StatusLista.cancelada) {
          todas = false;
          break;
        }
      }
      if (!todas) continue;
      final resp = await Responsavel.atual(db: _db);
      await doc.reference.update({
        'situacao': SituacaoCorte.cortado.name,
        'cortadoEm': FieldValue.serverTimestamp(),
        'cortadoPor': resp.nome,
      });
    }
  }
}
