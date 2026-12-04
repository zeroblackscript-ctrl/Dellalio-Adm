import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';

import '../models/leitura.dart';
import '../models/models.dart';
import '../util/normalizar.dart';
import 'aviso_service.dart';
import 'estoque_service.dart';
import 'responsavel.dart';

class RequisicaoException implements Exception {
  final String mensagem;
  const RequisicaoException(this.mensagem);
  @override
  String toString() => mensagem;
}

/// Pedidos de material da produção (`requisicoes`) e quem pode pedir
/// (`pessoas_producao`). A produção cria e acompanha pelo web dela; o
/// galpão separa e entrega pelo Cérebro ou pelo Gerenciador. A entrega é um
/// comprovante de retirada normal (baixa no estoque, numerado).
class RequisicaoService {
  RequisicaoService({FirebaseFirestore? db, this.registradoNo = 'Cérebro'})
    : _db = db ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  /// "Cérebro" ou "Gerenciador" (vai no comprovante da entrega).
  final String registradoNo;

  /// Trocável nos testes/prévia e no `main` do Gerenciador.
  static RequisicaoService instancia = RequisicaoService();

  CollectionReference<Map<String, dynamic>> get _col => _db.collection('requisicoes');
  CollectionReference<Map<String, dynamic>> get _pessoas => _db.collection('pessoas_producao');

  // ============================================================ pessoas

  static String hashPin(String pessoaId, String pin) =>
      sha256.convert(utf8.encode('dellalio:$pessoaId:${pin.trim()}')).toString();

  static bool pinValido(String pin) => RegExp(r'^\d{4}$').hasMatch(pin.trim());

  static bool conferirPin(PessoaProducao p, String pin) => p.ativo && p.pinHash == hashPin(p.id, pin);

  Future<String> criarPessoa({required String nome, String? funcao, required String pin}) async {
    final n = nome.trim();
    if (n.isEmpty) throw const RequisicaoException('Escreva o nome.');
    if (!pinValido(pin)) throw const RequisicaoException('O PIN tem 4 números.');
    final existentes = await _pessoas.get();
    final repetido = existentes.docs
        .map(PessoaProducao.fromFirestore)
        .any((p) => p.ativo && normalizar(p.nome) == normalizar(n));
    if (repetido) throw RequisicaoException('Já existe "$n" na produção. Use um sobrenome.');
    final ref = _pessoas.doc();
    await ref.set(semNulos({
      'nome': n,
      'funcao': funcao == null || funcao.trim().isEmpty ? null : funcao.trim(),
      'pinHash': hashPin(ref.id, pin),
      'ativo': true,
      'criadoEm': FieldValue.serverTimestamp(),
    }));
    return ref.id;
  }

  Future<void> editarPessoa(String id, {required String nome, String? funcao}) async {
    if (nome.trim().isEmpty) throw const RequisicaoException('Escreva o nome.');
    await _pessoas.doc(id).update({
      'nome': nome.trim(),
      'funcao': funcao == null || funcao.trim().isEmpty ? null : funcao.trim(),
    });
  }

  Future<void> trocarPin(String id, String pin) async {
    if (!pinValido(pin)) throw const RequisicaoException('O PIN tem 4 números.');
    await _pessoas.doc(id).update({'pinHash': hashPin(id, pin)});
  }

  Future<void> ativarPessoa(String id, bool ativo) => _pessoas.doc(id).update({'ativo': ativo});

  // ========================================================= requisições

  /// Pedido novo da produção. Numerado em sequência; vira aviso no Cérebro.
  Future<Requisicao> criar({
    required PessoaProducao pessoa,
    required List<ItemRequisicao> itens,
    String? clienteNome,
    String? sequenciaId,
    String? observacao,
    bool urgente = false,
  }) async {
    String? t(String? s) => s == null || s.trim().isEmpty ? null : s.trim();
    final validos = itens.where((i) => i.quantidade > 0 && i.nome.trim().isNotEmpty).toList();
    if (validos.isEmpty) throw const RequisicaoException('Escolha pelo menos um material.');
    final contadorRef = _db.collection('contadores').doc('requisicoes');
    final ref = _col.doc();
    final r = await _db.runTransaction<Requisicao>((tx) async {
      final contador = await tx.get(contadorRef);
      final numero = lerNum(contador.data()?['ultimo']).toInt() + 1;
      final req = Requisicao(
        id: ref.id,
        numero: numero,
        solicitanteId: pessoa.id,
        solicitanteNome: pessoa.nome,
        solicitanteFuncao: pessoa.funcao,
        itens: validos,
        clienteNome: t(clienteNome),
        sequenciaId: sequenciaId,
        observacao: t(observacao),
        urgente: urgente,
      );
      tx.set(ref, {
        ...semNulos({
          'numero': numero,
          'solicitanteId': pessoa.id,
          'solicitanteNome': pessoa.nome,
          'solicitanteFuncao': pessoa.funcao,
          'itens': [for (final i in validos) i.toMap()],
          'clienteNome': req.clienteNome,
          'sequenciaId': sequenciaId,
          'observacao': req.observacao,
        }),
        'urgente': urgente,
        'situacao': SituacaoRequisicao.nova.name,
        'criadoEm': FieldValue.serverTimestamp(),
        'atualizadoEm': FieldValue.serverTimestamp(),
      });
      tx.set(contadorRef, {'ultimo': numero}, SetOptions(merge: true));
      return req;
    });
    await AvisoService(db: _db).registrar(
      TipoAviso.pedidoProducao,
      '${urgente ? 'URGENTE · ' : ''}Pedido nº ${r.numeroFormatado} de ${pessoa.nome}: '
      '${validos.length} ${validos.length == 1 ? 'item' : 'itens'}${r.clienteNome == null ? '' : ' (${r.clienteNome})'}',
    );
    return r;
  }

  Future<void> _situacao(String id, SituacaoRequisicao s, [Map<String, dynamic> extra = const {}]) async {
    final resp = await Responsavel.atual(db: _db);
    await _col.doc(id).update({
      'situacao': s.name,
      'atendidoPor': resp.nome,
      'atualizadoEm': FieldValue.serverTimestamp(),
      ...extra,
    });
  }

  Future<void> separar(String id) => _situacao(id, SituacaoRequisicao.separando);

  Future<void> marcarPronta(String id) => _situacao(id, SituacaoRequisicao.pronta);

  Future<void> recusar(String id, String motivo) {
    final m = motivo.trim();
    if (m.isEmpty) throw const RequisicaoException('Diga o motivo pra quem pediu.');
    return _situacao(id, SituacaoRequisicao.recusada, {'motivoRecusa': m});
  }

  /// Quem pediu desiste (só enquanto ninguém começou a separar).
  Future<void> cancelar(String id) async {
    await _db.runTransaction((tx) async {
      final s = await tx.get(_col.doc(id));
      final r = Requisicao.fromFirestore(s);
      if (r.situacao != SituacaoRequisicao.nova) {
        throw const RequisicaoException('O galpão já começou a separar. Fale com eles.');
      }
      tx.update(s.reference, {'situacao': SituacaoRequisicao.cancelada.name, 'atualizadoEm': FieldValue.serverTimestamp()});
    });
  }

  /// Entrega: [quantidades] por índice do item (falta = a pedida). Os itens
  /// do cadastro saem num comprovante de retirada em nome de quem pediu;
  /// texto livre só fica anotado como entregue.
  Future<Requisicao> entregar(
    Requisicao r, {
    Map<int, double> quantidades = const {},
    String? assinaturaPng,
    EstoqueService? estoque,
  }) async {
    if (!r.situacao.aberta) throw RequisicaoException('Pedido ${r.situacao.rotulo.toLowerCase()}.');
    final itens = [
      for (final (i, it) in r.itens.indexed) it.comEntregue(quantidades[i] ?? it.quantidade),
    ];
    final doCadastro = itens.where((i) => i.doCadastro && (i.quantidadeEntregue ?? 0) > 0).toList();
    if (itens.every((i) => (i.quantidadeEntregue ?? 0) <= 0)) {
      throw const RequisicaoException('Nada para entregar. Para não entregar nada, recuse o pedido.');
    }
    Comprovante? comp;
    if (doCadastro.isNotEmpty) {
      comp = await (estoque ?? EstoqueService(db: _db)).registrarComprovante(
        tipo: TipoComprovante.retirada,
        itens: [for (final i in doCadastro) ItemPedidoComprovante(i.materialId!, i.quantidadeEntregue!)],
        motivo: 'Pedido da produção nº ${r.numeroFormatado}',
        recebedorNome: r.solicitanteNome,
        recebedorFuncao: r.solicitanteFuncao,
        clienteNome: r.clienteNome,
        observacao: r.observacao,
        assinaturaPng: assinaturaPng,
        registradoNo: registradoNo,
      );
    }
    await _situacao(r.id, SituacaoRequisicao.entregue, {
      'itens': [for (final i in itens) i.toMap()],
      'comprovanteId': ?comp?.id,
      'comprovanteNumero': ?comp?.numero,
      'entregueEm': FieldValue.serverTimestamp(),
    });
    return Requisicao.fromMap(r.id, {
      ...(await _col.doc(r.id).get()).data() ?? const {},
    });
  }
}
