import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/models.dart';

/// Consultas ao vivo usadas pelas telas. As automações mudam os dados
/// sozinhas, então tudo aqui é `snapshots()`.
class Consultas {
  Consultas({FirebaseFirestore? db}) : _db = db ?? FirebaseFirestore.instance;
  final FirebaseFirestore _db;

  /// Trocável nos testes/prévia (Firestore falso).
  static Consultas instancia = Consultas();

  Stream<List<MaterialEstoque>> materiais({bool incluirInativos = false}) =>
      _db.collection('materiais').snapshots().map((s) {
        final lista = s.docs.map(MaterialEstoque.fromFirestore).where(
          (m) => incluirInativos || m.ativo,
        ).toList()
          ..sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
        return lista;
      });

  Stream<MaterialEstoque?> material(String id) => _db
      .collection('materiais')
      .doc(id)
      .snapshots()
      .map((d) => d.exists ? MaterialEstoque.fromFirestore(d) : null);

  /// Listas que ainda seguram reserva, em ordem de chegada.
  Stream<List<ListaCorte>> listasAtivas() => _db
      .collection('listas_corte')
      .where('status', whereIn: [
        StatusLista.lida.name,
        StatusLista.reservada.name,
        StatusLista.aguardandoCompra.name,
        StatusLista.pronta.name,
      ])
      .snapshots()
      .map((s) => s.docs.map(ListaCorte.fromFirestore).toList()
        ..sort(_porChegada));

  Stream<List<ListaCorte>> listasRecentes({int limite = 50}) => _db
      .collection('listas_corte')
      .orderBy('criadoEm', descending: true)
      .limit(limite)
      .snapshots()
      .map((s) => s.docs.map(ListaCorte.fromFirestore).toList());

  Stream<ListaCorte?> lista(String id) => _db
      .collection('listas_corte')
      .doc(id)
      .snapshots()
      .map((d) => d.exists ? ListaCorte.fromFirestore(d) : null);

  Stream<List<Movimentacao>> movimentacoesRecentes({int limite = 10}) => _db
      .collection('movimentacoes')
      .orderBy('criadoEm', descending: true)
      .limit(limite)
      .snapshots()
      .map((s) => s.docs.map(Movimentacao.fromFirestore).toList());

  Stream<List<Movimentacao>> movimentacoesDoMaterial(
    String materialId, {
    int limite = 20,
  }) => _db
      .collection('movimentacoes')
      .where('materialId', isEqualTo: materialId)
      .orderBy('criadoEm', descending: true)
      .limit(limite)
      .snapshots()
      .map((s) => s.docs.map(Movimentacao.fromFirestore).toList());

  Stream<List<PedidoCompra>> pedidos(StatusPedido status) => _db
      .collection('pedidos_compra')
      .where('status', isEqualTo: status.name)
      .snapshots()
      .map((s) => s.docs.map(PedidoCompra.fromFirestore).toList()
        ..sort((a, b) {
          // "Sem fornecedor" por último.
          if (a.semFornecedor != b.semFornecedor) return a.semFornecedor ? 1 : -1;
          return a.fornecedorNome.compareTo(b.fornecedorNome);
        }));

  Stream<List<Fornecedor>> fornecedores() => _db
      .collection('fornecedores')
      .snapshots()
      .map((s) => s.docs.map(Fornecedor.fromFirestore).toList()
        ..sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase())));

  /// Notas com item esperando confirmação (embalagem, "É X?").
  Stream<List<NotaFiscal>> notasPendentes() => _db
      .collection('notas_fiscais')
      .where('status', isEqualTo: StatusNota.parcial.name)
      .snapshots()
      .map((s) => s.docs
          .map(NotaFiscal.fromFirestore)
          .where((n) => n.itens.any((i) => i.situacao == SituacaoItemNota.confirmar))
          .toList());

  Stream<NotaFiscal?> nota(String id) => _db
      .collection('notas_fiscais')
      .doc(id)
      .snapshots()
      .map((d) => d.exists ? NotaFiscal.fromFirestore(d) : null);

  /// Movimentações a partir de [desde] (mais novas primeiro).
  Stream<List<Movimentacao>> movimentacoesDesde(DateTime desde, {int limite = 2000}) => _db
      .collection('movimentacoes')
      .where('criadoEm', isGreaterThanOrEqualTo: Timestamp.fromDate(desde))
      .orderBy('criadoEm', descending: true)
      .limit(limite)
      .snapshots()
      .map((s) => s.docs.map(Movimentacao.fromFirestore).toList());

  /// Comprovantes de retirada/entrada, mais novos primeiro.
  Stream<List<Comprovante>> comprovantes({DateTime? desde, int limite = 500}) {
    Query<Map<String, dynamic>> q = _db.collection('comprovantes');
    if (desde != null) q = q.where('criadoEm', isGreaterThanOrEqualTo: Timestamp.fromDate(desde));
    return q
        .orderBy('criadoEm', descending: true)
        .limit(limite)
        .snapshots()
        // O número é sequencial: desempata registros no mesmo segundo.
        .map((s) => s.docs.map(Comprovante.fromFirestore).toList()..sort((a, b) => b.numero.compareTo(a.numero)));
  }

  Stream<Comprovante?> comprovante(String id) => _db
      .collection('comprovantes')
      .doc(id)
      .snapshots()
      .map((d) => d.exists ? Comprovante.fromFirestore(d) : null);

  /// Ferramentas em ordem de nome (baixadas só se pedir).
  Stream<List<Ferramenta>> ferramentas({bool incluirBaixadas = false}) =>
      _db.collection('ferramentas').snapshots().map((s) {
        final lista = s.docs.map(Ferramenta.fromFirestore).where((f) => incluirBaixadas || f.ativa).toList()
          ..sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
        return lista;
      });

  Stream<Ferramenta?> ferramenta(String id) => _db
      .collection('ferramentas')
      .doc(id)
      .snapshots()
      .map((d) => d.exists ? Ferramenta.fromFirestore(d) : null);

  /// Histórico de uma ferramenta, mais novo primeiro (ordena aqui: assim
  /// não precisa de índice composto).
  Stream<List<MovFerramenta>> movimentosDaFerramenta(String ferramentaId) => _db
      .collection('ferramentas_movimentos')
      .where('ferramentaId', isEqualTo: ferramentaId)
      .snapshots()
      .map((s) => s.docs.map(MovFerramenta.fromFirestore).toList()..sort(_maisNovoPrimeiro));

  /// Relatório: entregas e devoluções a partir de [desde], mais novas primeiro.
  Stream<List<MovFerramenta>> movimentosFerramentas({DateTime? desde, int limite = 1000}) {
    Query<Map<String, dynamic>> q = _db.collection('ferramentas_movimentos');
    if (desde != null) q = q.where('criadoEm', isGreaterThanOrEqualTo: Timestamp.fromDate(desde));
    return q
        .orderBy('criadoEm', descending: true)
        .limit(limite)
        .snapshots()
        .map((s) => s.docs.map(MovFerramenta.fromFirestore).toList());
  }

  /// Sem data do servidor ainda = acabou de ser gravado = mais novo.
  static int _maisNovoPrimeiro(MovFerramenta a, MovFerramenta b) {
    final da = a.criadoEm, dbb = b.criadoEm;
    if (da == null && dbb == null) return 0;
    if (da == null) return -1;
    if (dbb == null) return 1;
    return dbb.compareTo(da);
  }

  // ------------------------------------------------------ sequência da CNC

  /// Fila da CNC (cortando + na fila), na ordem de corte.
  Stream<List<ItemSequencia>> sequenciaAberta() => _db
      .collection('sequencia_corte')
      .where('situacao', whereIn: [SituacaoCorte.fila.name, SituacaoCorte.cortando.name])
      .snapshots()
      .map((s) => s.docs.map(ItemSequencia.fromFirestore).toList()..sort(ItemSequencia.comparar));

  /// Clientes já cortados, mais recentes primeiro.
  Stream<List<ItemSequencia>> sequenciaCortados({int limite = 30}) => _db
      .collection('sequencia_corte')
      .where('situacao', isEqualTo: SituacaoCorte.cortado.name)
      .snapshots()
      .map((s) {
        final l = s.docs.map(ItemSequencia.fromFirestore).toList()..sort(ItemSequencia.comparar);
        return l.take(limite).toList();
      });

  // -------------------------------------------------- pedidos da produção

  /// Pedidos ainda abertos (novo, separando, pronto). Urgentes primeiro.
  Stream<List<Requisicao>> requisicoesAbertas() => _db
      .collection('requisicoes')
      .where('situacao', whereIn: [
        SituacaoRequisicao.nova.name,
        SituacaoRequisicao.separando.name,
        SituacaoRequisicao.pronta.name,
      ])
      .snapshots()
      .map((s) => s.docs.map(Requisicao.fromFirestore).toList()..sort(Requisicao.comparar));

  /// Todos os pedidos a partir de [desde] (histórico), mais novos primeiro.
  Stream<List<Requisicao>> requisicoes({DateTime? desde, int limite = 300}) {
    Query<Map<String, dynamic>> q = _db.collection('requisicoes');
    if (desde != null) q = q.where('criadoEm', isGreaterThanOrEqualTo: Timestamp.fromDate(desde));
    return q
        .orderBy('criadoEm', descending: true)
        .limit(limite)
        .snapshots()
        .map((s) => s.docs.map(Requisicao.fromFirestore).toList()..sort((a, b) => b.numero.compareTo(a.numero)));
  }

  /// Pedidos de uma pessoa da produção (ordena aqui: sem índice composto).
  Stream<List<Requisicao>> requisicoesDe(String pessoaId, {int limite = 40}) => _db
      .collection('requisicoes')
      .where('solicitanteId', isEqualTo: pessoaId)
      .snapshots()
      .map((s) {
        final l = s.docs.map(Requisicao.fromFirestore).toList()..sort((a, b) => b.numero.compareTo(a.numero));
        return l.take(limite).toList();
      });

  Stream<Requisicao?> requisicao(String id) => _db
      .collection('requisicoes')
      .doc(id)
      .snapshots()
      .map((d) => d.exists ? Requisicao.fromFirestore(d) : null);

  /// Quem pode pedir material (ativos, ou todos com [incluirInativos]).
  Stream<List<PessoaProducao>> pessoasProducao({bool incluirInativos = false}) =>
      _db.collection('pessoas_producao').snapshots().map((s) {
        final l = s.docs.map(PessoaProducao.fromFirestore).where((p) => incluirInativos || p.ativo).toList()
          ..sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
        return l;
      });

  Stream<int> avisosNaoLidos() => _db
      .collection('avisos')
      .where('lido', isEqualTo: false)
      .snapshots()
      .map((s) => s.size);

  static int _porChegada(ListaCorte a, ListaCorte b) {
    final da = a.criadoEm, dbb = b.criadoEm;
    if (da == null && dbb == null) return a.id.compareTo(b.id);
    if (da == null) return 1; // ainda sem timestamp do servidor: acabou de chegar
    if (dbb == null) return -1;
    return da.compareTo(dbb);
  }

  static int porChegada(ListaCorte a, ListaCorte b) => _porChegada(a, b);
}
