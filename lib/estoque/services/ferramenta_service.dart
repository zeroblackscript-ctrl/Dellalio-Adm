import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/leitura.dart';
import '../models/models.dart';
import 'responsavel.dart';

class FerramentaException implements Exception {
  final String mensagem;
  const FerramentaException(this.mensagem);
  @override
  String toString() => mensagem;
}

/// Cadastro e controle de ferramentas: quem pegou, quem devolveu, onde
/// está. Toda mudança de situação grava junto (na mesma transação) uma linha
/// imutável em `ferramentas_movimentos`, que é o relatório.
class FerramentaService {
  FerramentaService({FirebaseFirestore? db, this.registradoNo = 'Cérebro'})
      : _db = db ?? FirebaseFirestore.instance;
  final FirebaseFirestore _db;

  /// "Cérebro" ou "Gerenciador": aparece no relatório.
  final String registradoNo;

  /// Trocável nos testes e na prévia das telas.
  static FerramentaService instancia = FerramentaService();

  CollectionReference<Map<String, dynamic>> get _ferramentas => _db.collection('ferramentas');
  CollectionReference<Map<String, dynamic>> get _movs => _db.collection('ferramentas_movimentos');

  static String? _t(String? s) => (s == null || s.trim().isEmpty) ? null : s.trim();

  Map<String, dynamic> _mov(
    Ferramenta f,
    TipoMovFerramenta tipo,
    Responsavel resp, {
    String? pessoaNome,
    String? pessoaFuncao,
    String? obra,
    String? observacao,
  }) => semNulos({
    'ferramentaId': f.id,
    'ferramentaNome': f.nome,
    'ferramentaCodigo': f.codigo,
    'tipo': tipo.name,
    'pessoaNome': _t(pessoaNome),
    'pessoaFuncao': _t(pessoaFuncao),
    'obra': _t(obra),
    'observacao': _t(observacao),
    'responsavelId': resp.id,
    'responsavelNome': resp.nome,
    'registradoNo': registradoNo,
    'criadoEm': FieldValue.serverTimestamp(),
  });

  /// Ferramenta nova, no galpão. Devolve o id.
  Future<String> criar(Ferramenta f) async {
    final nome = _t(f.nome);
    if (nome == null) throw const FerramentaException('Escreva o nome da ferramenta.');
    final resp = await Responsavel.atual(db: _db);
    final ref = _ferramentas.doc();
    final nova = Ferramenta(
      id: ref.id,
      nome: nome,
      codigo: _t(f.codigo),
      marca: _t(f.marca),
      local: _t(f.local),
      observacao: _t(f.observacao),
    );
    final lote = _db.batch()
      ..set(ref, {
        ...semNulos(nova.cadastroMap()),
        'situacao': SituacaoFerramenta.disponivel.name,
        'desde': FieldValue.serverTimestamp(),
        'criadoEm': FieldValue.serverTimestamp(),
        'atualizadoEm': FieldValue.serverTimestamp(),
      })
      ..set(_movs.doc(), _mov(nova, TipoMovFerramenta.cadastro, resp));
    await lote.commit();
    return ref.id;
  }

  /// "Editar dados": nome, código, marca, local, observação. Nunca a situação.
  Future<void> atualizar(Ferramenta f) async {
    final nome = _t(f.nome);
    if (nome == null) throw const FerramentaException('Escreva o nome da ferramenta.');
    await _ferramentas.doc(f.id).update({
      'nome': nome,
      'codigo': _t(f.codigo),
      'marca': _t(f.marca),
      'local': _t(f.local),
      'observacao': _t(f.observacao),
      'atualizadoEm': FieldValue.serverTimestamp(),
    });
  }

  /// Muda a situação e grava o histórico na mesma transação.
  Future<void> _mudar(
    String id,
    TipoMovFerramenta tipo,
    SituacaoFerramenta nova, {
    String? pessoaNome,
    String? pessoaFuncao,
    String? obra,
    String? observacao,
    bool exigeAtiva = true,
  }) async {
    final resp = await Responsavel.atual(db: _db);
    await _db.runTransaction((tx) async {
      final ref = _ferramentas.doc(id);
      final snap = await tx.get(ref);
      if (!snap.exists) throw const FerramentaException('Ferramenta não encontrada.');
      final f = Ferramenta.fromFirestore(snap);
      if (exigeAtiva && !f.ativa) throw const FerramentaException('Essa ferramenta foi baixada.');

      // Devolução sem nome: quem devolve é quem estava com ela.
      final pessoa = tipo == TipoMovFerramenta.devolucao ? (_t(pessoaNome) ?? f.comQuem) : pessoaNome;
      final funcao = tipo == TipoMovFerramenta.devolucao && _t(pessoaNome) == null ? f.comQuemFuncao : pessoaFuncao;
      final obraMov = tipo == TipoMovFerramenta.devolucao ? (_t(obra) ?? f.obra) : obra;

      tx.update(ref, {
        'situacao': nova.name,
        'comQuem': nova == SituacaoFerramenta.emUso ? _t(pessoaNome) : null,
        'comQuemFuncao': nova == SituacaoFerramenta.emUso ? _t(pessoaFuncao) : null,
        'obra': nova == SituacaoFerramenta.emUso ? _t(obra) : null,
        'desde': FieldValue.serverTimestamp(),
        'atualizadoEm': FieldValue.serverTimestamp(),
      });
      tx.set(
        _movs.doc(),
        _mov(f, tipo, resp, pessoaNome: pessoa, pessoaFuncao: funcao, obra: obraMov, observacao: observacao),
      );
    });
  }

  /// Saiu do galpão. Pessoa, função e obra são opcionais. Se já estava com
  /// alguém, vira repasse (o histórico mostra as duas entregas).
  Future<void> entregar(
    String id, {
    String? pessoaNome,
    String? pessoaFuncao,
    String? obra,
    String? observacao,
  }) => _mudar(
    id,
    TipoMovFerramenta.entrega,
    SituacaoFerramenta.emUso,
    pessoaNome: pessoaNome,
    pessoaFuncao: pessoaFuncao,
    obra: obra,
    observacao: observacao,
  );

  /// Voltou ao galpão (de uso ou de manutenção).
  Future<void> devolver(String id, {String? pessoaNome, String? observacao}) => _mudar(
    id,
    TipoMovFerramenta.devolucao,
    SituacaoFerramenta.disponivel,
    pessoaNome: pessoaNome,
    observacao: observacao,
  );

  Future<void> mandarParaManutencao(String id, {String? observacao}) => _mudar(
    id,
    TipoMovFerramenta.manutencao,
    SituacaoFerramenta.manutencao,
    observacao: observacao,
  );

  /// Perdida, quebrada sem conserto, vendida. Sai das listas, fica no histórico.
  Future<void> baixar(String id, {String? motivo}) => _mudar(
    id,
    TipoMovFerramenta.baixa,
    SituacaoFerramenta.baixada,
    observacao: motivo,
  );

  /// Desfaz a baixa: volta ao galpão.
  Future<void> reativar(String id, {String? observacao}) => _mudar(
    id,
    TipoMovFerramenta.devolucao,
    SituacaoFerramenta.disponivel,
    observacao: observacao ?? 'Reativada',
    exigeAtiva: false,
  );
}
