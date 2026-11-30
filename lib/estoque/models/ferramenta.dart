import 'package:cloud_firestore/cloud_firestore.dart';

import 'leitura.dart';

/// Onde a ferramenta está agora.
enum SituacaoFerramenta {
  disponivel('No galpão'),
  emUso('Com alguém'),
  manutencao('Em manutenção'),
  baixada('Baixada');

  const SituacaoFerramenta(this.rotulo);
  final String rotulo;

  static SituacaoFerramenta fromName(String? nome) =>
      values.where((v) => v.name == nome).firstOrNull ?? SituacaoFerramenta.disponivel;
}

/// O que aconteceu com a ferramenta (linha do histórico).
enum TipoMovFerramenta {
  cadastro('Cadastro'),
  entrega('Entrega'),
  devolucao('Devolução'),
  manutencao('Manutenção'),
  baixa('Baixa');

  const TipoMovFerramenta(this.rotulo);
  final String rotulo;

  static TipoMovFerramenta fromName(String? nome) =>
      values.where((v) => v.name == nome).firstOrNull ?? TipoMovFerramenta.cadastro;
}

/// Documento de `ferramentas/{id}`. Situação, "com quem" e "desde" só mudam
/// pelo FerramentaService, que grava junto a linha do histórico.
class Ferramenta {
  final String id;
  final String nome;

  /// Patrimônio / número de série / etiqueta. Opcional.
  final String? codigo;
  final String? marca;

  /// Onde fica guardada quando está no galpão.
  final String? local;
  final String? observacao;

  final SituacaoFerramenta situacao;

  /// Com quem está (só quando `emUso`). Opcional mesmo em uso: dá pra
  /// marcar que saiu sem dizer o nome.
  final String? comQuem;
  final String? comQuemFuncao;

  /// Obra / cliente para onde foi.
  final String? obra;

  /// Desde quando está na situação atual.
  final DateTime? desde;
  final DateTime? criadoEm;

  const Ferramenta({
    required this.id,
    required this.nome,
    this.codigo,
    this.marca,
    this.local,
    this.observacao,
    this.situacao = SituacaoFerramenta.disponivel,
    this.comQuem,
    this.comQuemFuncao,
    this.obra,
    this.desde,
    this.criadoEm,
  });

  bool get ativa => situacao != SituacaoFerramenta.baixada;

  /// "Furadeira Bosch · #F-012".
  String get nomeCompleto => [nome, if (codigo != null) '#$codigo'].join(' · ');

  factory Ferramenta.fromMap(String id, Map<String, dynamic> d) => Ferramenta(
    id: id,
    nome: lerTexto(d['nome']) ?? '(sem nome)',
    codigo: lerTexto(d['codigo']),
    marca: lerTexto(d['marca']),
    local: lerTexto(d['local']),
    observacao: lerTexto(d['observacao']),
    situacao: SituacaoFerramenta.fromName(d['situacao'] as String?),
    comQuem: lerTexto(d['comQuem']),
    comQuemFuncao: lerTexto(d['comQuemFuncao']),
    obra: lerTexto(d['obra']),
    desde: lerData(d['desde']),
    criadoEm: lerData(d['criadoEm']),
  );

  factory Ferramenta.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) =>
      Ferramenta.fromMap(doc.id, doc.data() ?? const {});

  /// Só os dados de cadastro (o que "Editar" pode mudar).
  Map<String, dynamic> cadastroMap() => {
    'nome': nome,
    'codigo': codigo,
    'marca': marca,
    'local': local,
    'observacao': observacao,
  };
}

/// Documento imutável de `ferramentas_movimentos/{id}`: o relatório de
/// quem pegou, quem devolveu, quando e para onde.
class MovFerramenta {
  final String id;
  final String ferramentaId;
  final String ferramentaNome;
  final String? ferramentaCodigo;
  final TipoMovFerramenta tipo;

  /// Entrega: quem recebeu. Devolução: quem estava com ela. Opcional.
  final String? pessoaNome;
  final String? pessoaFuncao;
  final String? obra;
  final String? observacao;
  final String responsavelId;
  final String responsavelNome;

  /// "Cérebro" ou "Gerenciador".
  final String registradoNo;
  final DateTime? criadoEm;

  const MovFerramenta({
    required this.id,
    required this.ferramentaId,
    required this.ferramentaNome,
    this.ferramentaCodigo,
    required this.tipo,
    this.pessoaNome,
    this.pessoaFuncao,
    this.obra,
    this.observacao,
    required this.responsavelId,
    required this.responsavelNome,
    required this.registradoNo,
    this.criadoEm,
  });

  factory MovFerramenta.fromMap(String id, Map<String, dynamic> d) => MovFerramenta(
    id: id,
    ferramentaId: lerTexto(d['ferramentaId']) ?? '',
    ferramentaNome: lerTexto(d['ferramentaNome']) ?? '',
    ferramentaCodigo: lerTexto(d['ferramentaCodigo']),
    tipo: TipoMovFerramenta.fromName(d['tipo'] as String?),
    pessoaNome: lerTexto(d['pessoaNome']),
    pessoaFuncao: lerTexto(d['pessoaFuncao']),
    obra: lerTexto(d['obra']),
    observacao: lerTexto(d['observacao']),
    responsavelId: lerTexto(d['responsavelId']) ?? '',
    responsavelNome: lerTexto(d['responsavelNome']) ?? '',
    registradoNo: lerTexto(d['registradoNo']) ?? 'Cérebro',
    criadoEm: lerData(d['criadoEm']),
  );

  factory MovFerramenta.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) =>
      MovFerramenta.fromMap(doc.id, doc.data() ?? const {});

  /// "Entregue a Carlos (Montador)", "Devolvida por Carlos", "Foi para manutenção".
  String get descricao {
    final quem = pessoaNome == null ? null : [pessoaNome, if (pessoaFuncao != null) '($pessoaFuncao)'].join(' ');
    return switch (tipo) {
      TipoMovFerramenta.cadastro => 'Cadastrada',
      TipoMovFerramenta.entrega => quem == null ? 'Saiu do galpão' : 'Entregue a $quem',
      TipoMovFerramenta.devolucao => quem == null ? 'Voltou ao galpão' : 'Devolvida por $quem',
      TipoMovFerramenta.manutencao => 'Foi para manutenção',
      TipoMovFerramenta.baixa => 'Baixada',
    };
  }
}
