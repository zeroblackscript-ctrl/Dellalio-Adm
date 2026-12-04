import 'package:cloud_firestore/cloud_firestore.dart';

import 'enums.dart';
import 'leitura.dart';

/// Caminho de um pedido da produção até o material chegar na bancada.
enum SituacaoRequisicao {
  nova('Novo'),
  separando('Separando'),
  pronta('Pronto pra retirar'),
  entregue('Entregue'),
  recusada('Recusado'),
  cancelada('Cancelado');

  const SituacaoRequisicao(this.rotulo);
  final String rotulo;

  bool get aberta => this == nova || this == separando || this == pronta;

  static SituacaoRequisicao fromName(String? nome) =>
      values.where((v) => v.name == nome).firstOrNull ?? SituacaoRequisicao.nova;
}

/// Uma linha do pedido. Sem [materialId] é texto livre ("cola de contato
/// 2,8 kg"): algo que não está no cadastro, pra comprar ou cadastrar.
class ItemRequisicao {
  final String? materialId;
  final String nome;
  final UnidadeEstoque? unidade;
  final double quantidade;

  /// Preenchida na entrega (pode ser menos que o pedido).
  final double? quantidadeEntregue;

  const ItemRequisicao({
    this.materialId,
    required this.nome,
    this.unidade,
    required this.quantidade,
    this.quantidadeEntregue,
  });

  bool get doCadastro => materialId != null;

  factory ItemRequisicao.fromMap(Map<String, dynamic> d) => ItemRequisicao(
    materialId: lerTexto(d['materialId']),
    nome: lerTexto(d['nome']) ?? '',
    unidade: UnidadeEstoque.tryFromName(d['unidade'] as String?),
    quantidade: lerNum(d['quantidade']),
    quantidadeEntregue: lerNumOuNulo(d['quantidadeEntregue']),
  );

  Map<String, dynamic> toMap() => semNulos({
    'materialId': materialId,
    'nome': nome,
    'unidade': unidade?.name,
    'quantidade': quantidade,
    'quantidadeEntregue': quantidadeEntregue,
  });

  ItemRequisicao comEntregue(double q) => ItemRequisicao(
    materialId: materialId,
    nome: nome,
    unidade: unidade,
    quantidade: quantidade,
    quantidadeEntregue: q,
  );
}

/// Documento de `requisicoes/{id}`: o pedido de material que a produção
/// faz pelo celular (dellalio-producao.web.app). Numerado por
/// `contadores/requisicoes`. A entrega gera um comprovante de retirada.
class Requisicao {
  final String id;
  final int numero;
  final String solicitanteId;
  final String solicitanteNome;
  final String? solicitanteFuncao;
  final List<ItemRequisicao> itens;

  /// Para qual cliente (normalmente um da sequência da CNC).
  final String? clienteNome;
  final String? sequenciaId;
  final String? observacao;
  final bool urgente;
  final SituacaoRequisicao situacao;

  /// Recusa: por quê. Visível pra quem pediu.
  final String? motivoRecusa;

  /// Quem do galpão mexeu por último (separou, entregou, recusou).
  final String? atendidoPor;
  final String? comprovanteId;
  final int? comprovanteNumero;
  final DateTime? criadoEm;
  final DateTime? atualizadoEm;
  final DateTime? entregueEm;

  const Requisicao({
    required this.id,
    required this.numero,
    required this.solicitanteId,
    required this.solicitanteNome,
    this.solicitanteFuncao,
    required this.itens,
    this.clienteNome,
    this.sequenciaId,
    this.observacao,
    this.urgente = false,
    this.situacao = SituacaoRequisicao.nova,
    this.motivoRecusa,
    this.atendidoPor,
    this.comprovanteId,
    this.comprovanteNumero,
    this.criadoEm,
    this.atualizadoEm,
    this.entregueEm,
  });

  /// "0042".
  String get numeroFormatado => numero.toString().padLeft(4, '0');

  /// "Carlos · Montador".
  String get solicitante => [solicitanteNome, ?solicitanteFuncao].join(' · ');

  factory Requisicao.fromMap(String id, Map<String, dynamic> d) => Requisicao(
    id: id,
    numero: lerNum(d['numero']).toInt(),
    solicitanteId: lerTexto(d['solicitanteId']) ?? '',
    solicitanteNome: lerTexto(d['solicitanteNome']) ?? '(sem nome)',
    solicitanteFuncao: lerTexto(d['solicitanteFuncao']),
    itens: lerListaMapas(d['itens']).map(ItemRequisicao.fromMap).toList(),
    clienteNome: lerTexto(d['clienteNome']),
    sequenciaId: lerTexto(d['sequenciaId']),
    observacao: lerTexto(d['observacao']),
    urgente: d['urgente'] == true,
    situacao: SituacaoRequisicao.fromName(d['situacao'] as String?),
    motivoRecusa: lerTexto(d['motivoRecusa']),
    atendidoPor: lerTexto(d['atendidoPor']),
    comprovanteId: lerTexto(d['comprovanteId']),
    comprovanteNumero: lerNumOuNulo(d['comprovanteNumero'])?.toInt(),
    criadoEm: lerData(d['criadoEm']),
    atualizadoEm: lerData(d['atualizadoEm']),
    entregueEm: lerData(d['entregueEm']),
  );

  factory Requisicao.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) =>
      Requisicao.fromMap(doc.id, doc.data() ?? const {});

  /// Novos primeiro entre os abertos; urgentes na frente.
  static int comparar(Requisicao a, Requisicao b) {
    if (a.urgente != b.urgente && a.situacao.aberta && b.situacao.aberta) {
      return a.urgente ? -1 : 1;
    }
    return b.numero.compareTo(a.numero);
  }
}

/// Documento de `pessoas_producao/{id}`: quem pode pedir material. Entra no
/// web da produção com o nome e um PIN de 4 dígitos.
class PessoaProducao {
  final String id;
  final String nome;
  final String? funcao;

  /// SHA-256 de `dellalio:<id>:<pin>` (o PIN em si nunca é gravado).
  final String pinHash;
  final bool ativo;
  final DateTime? criadoEm;

  const PessoaProducao({
    required this.id,
    required this.nome,
    this.funcao,
    required this.pinHash,
    this.ativo = true,
    this.criadoEm,
  });

  factory PessoaProducao.fromMap(String id, Map<String, dynamic> d) => PessoaProducao(
    id: id,
    nome: lerTexto(d['nome']) ?? '(sem nome)',
    funcao: lerTexto(d['funcao']),
    pinHash: lerTexto(d['pinHash']) ?? '',
    ativo: d['ativo'] != false,
    criadoEm: lerData(d['criadoEm']),
  );

  factory PessoaProducao.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) =>
      PessoaProducao.fromMap(doc.id, doc.data() ?? const {});
}
