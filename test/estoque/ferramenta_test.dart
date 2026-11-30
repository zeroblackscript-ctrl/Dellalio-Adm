import 'package:DELLALIO/estoque/models/models.dart';
import 'package:DELLALIO/estoque/services/consultas.dart';
import 'package:DELLALIO/estoque/services/ferramenta_service.dart';
import 'package:DELLALIO/estoque/services/responsavel.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late FakeFirebaseFirestore db;
  late FerramentaService svc;

  Future<Ferramenta> ler(String id) async => Ferramenta.fromFirestore(await db.collection('ferramentas').doc(id).get());

  Future<List<MovFerramenta>> historico(String id) => Consultas(db: db).movimentosDaFerramenta(id).first;

  setUp(() {
    db = FakeFirebaseFirestore();
    svc = FerramentaService(db: db, registradoNo: 'Gerenciador');
    Responsavel.fixoParaTeste = const Responsavel('j', 'João');
  });

  tearDown(() => Responsavel.fixoParaTeste = null);

  test('cadastro nasce no galpão e registra o cadastro no histórico', () async {
    final id = await svc.criar(const Ferramenta(id: '', nome: ' Furadeira Bosch ', codigo: 'F-012', local: 'Armário 2'));
    final f = await ler(id);
    expect(f.nome, 'Furadeira Bosch');
    expect(f.codigo, 'F-012');
    expect(f.situacao, SituacaoFerramenta.disponivel);
    expect(f.comQuem, isNull);
    final h = await historico(id);
    expect(h.single.tipo, TipoMovFerramenta.cadastro);
    expect(h.single.responsavelNome, 'João');
    expect(h.single.registradoNo, 'Gerenciador');
  });

  test('nome vazio não cadastra', () async {
    expect(() => svc.criar(const Ferramenta(id: '', nome: '  ')), throwsA(isA<FerramentaException>()));
  });

  test('entrega com pessoa e devolução sem nome usa quem estava com ela', () async {
    final id = await svc.criar(const Ferramenta(id: '', nome: 'Serra circular'));
    await svc.entregar(id, pessoaNome: 'Carlos Souza', pessoaFuncao: 'Montador', obra: 'Rodrigues');
    var f = await ler(id);
    expect(f.situacao, SituacaoFerramenta.emUso);
    expect(f.comQuem, 'Carlos Souza');
    expect(f.obra, 'Rodrigues');

    await svc.devolver(id, observacao: 'Sem a chave');
    f = await ler(id);
    expect(f.situacao, SituacaoFerramenta.disponivel);
    expect(f.comQuem, isNull);
    expect(f.obra, isNull);

    final h = await historico(id);
    final devolucao = h.firstWhere((m) => m.tipo == TipoMovFerramenta.devolucao);
    expect(devolucao.pessoaNome, 'Carlos Souza');
    expect(devolucao.pessoaFuncao, 'Montador');
    expect(devolucao.obra, 'Rodrigues');
    expect(devolucao.descricao, 'Devolvida por Carlos Souza (Montador)');
    final entrega = h.firstWhere((m) => m.tipo == TipoMovFerramenta.entrega);
    expect(entrega.descricao, 'Entregue a Carlos Souza (Montador)');
  });

  test('pessoa não é obrigatória na entrega', () async {
    final id = await svc.criar(const Ferramenta(id: '', nome: 'Trena 5m'));
    await svc.entregar(id);
    final f = await ler(id);
    expect(f.situacao, SituacaoFerramenta.emUso);
    expect(f.comQuem, isNull);
    final entrega = (await historico(id)).firstWhere((m) => m.tipo == TipoMovFerramenta.entrega);
    expect(entrega.descricao, 'Saiu do galpão');
  });

  test('baixada sai da lista, não pode ser entregue e pode ser reativada', () async {
    final id = await svc.criar(const Ferramenta(id: '', nome: 'Lixadeira'));
    await svc.baixar(id, motivo: 'Motor queimou');
    expect((await ler(id)).situacao, SituacaoFerramenta.baixada);
    expect(await Consultas(db: db).ferramentas().first, isEmpty);
    expect(await Consultas(db: db).ferramentas(incluirBaixadas: true).first, hasLength(1));
    expect(() => svc.entregar(id, pessoaNome: 'Ana'), throwsA(isA<FerramentaException>()));

    await svc.reativar(id);
    expect((await ler(id)).situacao, SituacaoFerramenta.disponivel);
  });

  test('editar dados não mexe na situação', () async {
    final id = await svc.criar(const Ferramenta(id: '', nome: 'Parafusadeira'));
    await svc.entregar(id, pessoaNome: 'Ana');
    final f = await ler(id);
    await svc.atualizar(Ferramenta(id: id, nome: 'Parafusadeira Makita', codigo: 'P-3', situacao: SituacaoFerramenta.disponivel));
    final depois = await ler(id);
    expect(depois.nome, 'Parafusadeira Makita');
    expect(depois.situacao, f.situacao);
    expect(depois.comQuem, 'Ana');
  });
}
