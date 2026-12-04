import 'package:DELLALIO/estoque/models/models.dart';
import 'package:DELLALIO/estoque/services/consultas.dart';
import 'package:DELLALIO/estoque/services/estoque_service.dart';
import 'package:DELLALIO/estoque/services/lista_service.dart';
import 'package:DELLALIO/estoque/services/requisicao_service.dart';
import 'package:DELLALIO/estoque/services/responsavel.dart';
import 'package:DELLALIO/estoque/services/sequencia_service.dart';
import 'package:DELLALIO/estoque/util/qr.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late FakeFirebaseFirestore db;
  late SequenciaService seq;
  late RequisicaoService req;

  setUp(() {
    db = FakeFirebaseFirestore();
    seq = SequenciaService(db: db);
    req = RequisicaoService(db: db, registradoNo: 'Gerenciador');
    Responsavel.fixoParaTeste = const Responsavel('k', 'Kauan Campos');
  });

  tearDown(() => Responsavel.fixoParaTeste = null);

  Future<List<ItemSequencia>> fila() => Consultas(db: db).sequenciaAberta().first;

  Future<void> material(String id, {double fisico = 10, double reservado = 0}) => db.collection('materiais').doc(id).set({
    'nome': 'MDF $id',
    'categoria': CategoriaMaterial.chapa.name,
    'unidade': UnidadeEstoque.ch.name,
    'estoqueFisico': fisico,
    'estoqueReservado': reservado,
    'ativo': true,
  });

  Future<void> lista(String id, String cliente, {String materialId = 'branco', double reservado = 3}) =>
      db.collection('listas_corte').doc(id).set({
        'arquivoNome': '$id.pdf',
        'arquivoHash': id,
        'software': SoftwareLista.dinabox.name,
        'clienteNome': cliente,
        'projetoNome': 'Cozinha',
        'status': StatusLista.pronta.name,
        'itens': [
          {
            'descricaoOriginal': 'MDF branco 15mm',
            'quantidadeOriginal': reservado,
            'unidadeOriginal': 'ch',
            'quantidade': reservado,
            'unidade': 'ch',
            'materialId': materialId,
            'materialNome': 'MDF $materialId',
            'situacao': SituacaoItem.ok.name,
            'qtdReservada': reservado,
          },
        ],
        'criadoEm': DateTime(2026, 12, 1),
      });

  group('sequência da CNC', () {
    test('clientes entram no fim, "furar a fila" vai pro começo', () async {
      await seq.adicionar(clienteNome: 'Rodrigues');
      await seq.adicionar(clienteNome: 'Silva');
      await seq.adicionar(clienteNome: 'Urgente Ltda', noInicio: true);
      expect((await fila()).map((i) => i.clienteNome), ['Urgente Ltda', 'Rodrigues', 'Silva']);
    });

    test('nome vazio não entra', () async {
      expect(() => seq.adicionar(clienteNome: '  '), throwsA(isA<SequenciaException>()));
    });

    test('reordenar e mover', () async {
      final a = await seq.adicionar(clienteNome: 'A');
      final b = await seq.adicionar(clienteNome: 'B');
      final c = await seq.adicionar(clienteNome: 'C');
      await seq.reordenar([c, a, b]);
      expect((await fila()).map((i) => i.clienteNome), ['C', 'A', 'B']);
      await seq.mover(b, -1);
      expect((await fila()).map((i) => i.clienteNome), ['C', 'B', 'A']);
      await seq.mover(a, -999);
      expect((await fila()).map((i) => i.clienteNome), ['A', 'C', 'B']);
    });

    test('quem está na máquina fica no topo; voltar pra fila vira o próximo', () async {
      await seq.adicionar(clienteNome: 'A');
      final b = await seq.adicionar(clienteNome: 'B');
      await seq.iniciar(b);
      var f = await fila();
      expect(f.first.clienteNome, 'B');
      expect(f.first.situacao, SituacaoCorte.cortando);
      await seq.voltarParaFila(b);
      f = await fila();
      expect(f.map((i) => i.clienteNome), ['B', 'A']);
      expect(f.first.situacao, SituacaoCorte.fila);
    });

    test('lista do mesmo cliente junta no item que já está na fila', () async {
      await lista('l1', 'Rodrigues');
      await lista('l2', 'rodrigues ');
      final l1 = ListaCorte.fromFirestore(await db.collection('listas_corte').doc('l1').get());
      final l2 = ListaCorte.fromFirestore(await db.collection('listas_corte').doc('l2').get());
      final id1 = await seq.adicionarLista(l1);
      final id2 = await seq.adicionarLista(l2);
      expect(id2, id1);
      final f = await fila();
      expect(f.single.listaIds, ['l1', 'l2']);
    });

    test('cortado dá baixa no reservado das listas ligadas', () async {
      await material('branco', fisico: 10, reservado: 3);
      await lista('l1', 'Rodrigues', reservado: 3);
      final id = await seq.adicionar(clienteNome: 'Rodrigues', listaIds: ['l1']);
      await seq.concluir(id, listas: ListaService(db: db, estoque: EstoqueService(db: db)));
      final m = MaterialEstoque.fromFirestore(await db.collection('materiais').doc('branco').get());
      expect(m.estoqueFisico, 7);
      expect(m.estoqueReservado, 0);
      final l = ListaCorte.fromFirestore(await db.collection('listas_corte').doc('l1').get());
      expect(l.status, StatusLista.cortada);
      expect(await fila(), isEmpty);
      final cortados = await Consultas(db: db).sequenciaCortados().first;
      expect(cortados.single.cortadoPor, 'Kauan Campos');
    });

    test('cortar a lista pela aba Projetos tira o cliente da fila quando era a última', () async {
      await material('branco', fisico: 10, reservado: 6);
      await lista('l1', 'Rodrigues');
      await lista('l2', 'Rodrigues');
      await seq.adicionar(clienteNome: 'Rodrigues', listaIds: ['l1', 'l2']);
      final listas = ListaService(db: db, estoque: EstoqueService(db: db));
      await listas.marcarCortada('l1');
      expect((await fila()).single.situacao, SituacaoCorte.fila);
      await listas.marcarCortada('l2');
      expect(await fila(), isEmpty);
    });
  });

  group('pedidos da produção', () {
    Future<PessoaProducao> pessoa() async {
      final id = await req.criarPessoa(nome: 'Carlos', funcao: 'Montador', pin: '1234');
      return PessoaProducao.fromFirestore(await db.collection('pessoas_producao').doc(id).get());
    }

    test('PIN confere só com o certo, e nunca é gravado', () async {
      final p = await pessoa();
      expect(RequisicaoService.conferirPin(p, '1234'), isTrue);
      expect(RequisicaoService.conferirPin(p, '4321'), isFalse);
      expect(p.pinHash, isNot(contains('1234')));
      await req.trocarPin(p.id, '9999');
      final depois = PessoaProducao.fromFirestore(await db.collection('pessoas_producao').doc(p.id).get());
      expect(RequisicaoService.conferirPin(depois, '9999'), isTrue);
      expect(RequisicaoService.conferirPin(depois, '1234'), isFalse);
    });

    test('PIN precisa ter 4 números e nome não repete', () async {
      await pessoa();
      expect(() => req.criarPessoa(nome: 'Zé', pin: '12a4'), throwsA(isA<RequisicaoException>()));
      expect(() => req.criarPessoa(nome: ' carlos ', pin: '1111'), throwsA(isA<RequisicaoException>()));
    });

    test('pessoa desativada não entra', () async {
      final p = await pessoa();
      await req.ativarPessoa(p.id, false);
      final d = PessoaProducao.fromFirestore(await db.collection('pessoas_producao').doc(p.id).get());
      expect(RequisicaoService.conferirPin(d, '1234'), isFalse);
    });

    test('pedido numerado, aviso pro Cérebro, aparece nos abertos', () async {
      final p = await pessoa();
      final r1 = await req.criar(pessoa: p, itens: const [ItemRequisicao(materialId: 'branco', nome: 'MDF branco', unidade: UnidadeEstoque.ch, quantidade: 2)]);
      final r2 = await req.criar(pessoa: p, itens: const [ItemRequisicao(nome: 'Cola de contato', quantidade: 1)], urgente: true, clienteNome: 'Rodrigues');
      expect(r1.numero, 1);
      expect(r2.numero, 2);
      final abertos = await Consultas(db: db).requisicoesAbertas().first;
      expect(abertos.map((r) => r.numero), [2, 1]); // urgente na frente
      final avisos = await db.collection('avisos').get();
      expect(avisos.docs.map((d) => d['tipo']), everyElement(TipoAviso.pedidoProducao.name));
      expect(avisos.docs.map((d) => d['texto'] as String), contains(startsWith('URGENTE')));
      final meus = await Consultas(db: db).requisicoesDe(p.id).first;
      expect(meus.length, 2);
    });

    test('pedido vazio não vai', () async {
      final p = await pessoa();
      expect(() => req.criar(pessoa: p, itens: const [ItemRequisicao(nome: 'x', quantidade: 0)]), throwsA(isA<RequisicaoException>()));
    });

    test('entregar gera comprovante de retirada em nome de quem pediu e baixa o estoque', () async {
      await material('branco', fisico: 10);
      final p = await pessoa();
      final r = await req.criar(
        pessoa: p,
        clienteNome: 'Rodrigues',
        itens: const [
          ItemRequisicao(materialId: 'branco', nome: 'MDF branco', unidade: UnidadeEstoque.ch, quantidade: 3),
          ItemRequisicao(nome: 'Cola de contato', quantidade: 1),
        ],
      );
      await req.separar(r.id);
      final feita = await req.entregar(r, quantidades: {0: 2}, estoque: EstoqueService(db: db));
      expect(feita.situacao, SituacaoRequisicao.entregue);
      expect(feita.itens[0].quantidadeEntregue, 2);
      expect(feita.itens[1].quantidadeEntregue, 1);
      expect(feita.atendidoPor, 'Kauan Campos');
      final m = MaterialEstoque.fromFirestore(await db.collection('materiais').doc('branco').get());
      expect(m.estoqueFisico, 8);
      final c = Comprovante.fromFirestore(await db.collection('comprovantes').doc(feita.comprovanteId).get());
      expect(c.tipo, TipoComprovante.retirada);
      expect(c.recebedorNome, 'Carlos');
      expect(c.recebedorFuncao, 'Montador');
      expect(c.clienteNome, 'Rodrigues');
      expect(c.motivo, 'Pedido da produção nº 0001');
      expect(c.registradoNo, 'Gerenciador');
      expect(c.itens.single.quantidade, 2);
    });

    test('recusar pede motivo; cancelar só enquanto novo', () async {
      final p = await pessoa();
      final r = await req.criar(pessoa: p, itens: const [ItemRequisicao(nome: 'Parafuso', quantidade: 10)]);
      expect(() => req.recusar(r.id, ' '), throwsA(isA<RequisicaoException>()));
      final r2 = await req.criar(pessoa: p, itens: const [ItemRequisicao(nome: 'Parafuso', quantidade: 10)]);
      await req.separar(r2.id);
      expect(() => req.cancelar(r2.id), throwsA(isA<RequisicaoException>()));
      await req.cancelar(r.id);
      final d = Requisicao.fromFirestore(await db.collection('requisicoes').doc(r.id).get());
      expect(d.situacao, SituacaoRequisicao.cancelada);
    });
  });

  group('QR', () {
    test('link novo, curto, com # e etiqueta antiga', () {
      expect(qrDoMaterial('AbC_1'), 'https://dellalio-a1.web.app/material/AbC_1');
      expect(idDoQr(qrDoMaterial('AbC_1')), 'AbC_1');
      expect(idDoQr('https://dellalio-a1.web.app/#/material/x9'), 'x9');
      expect(idDoQr('https://dellalio-producao.web.app/m/x9'), 'x9');
      expect(idDoQr('  dellalio://material/louro  '), 'louro');
      expect(idDoQr('https://outra.coisa/material/1'), isNull);
      expect(idDoQr(null), isNull);
    });
  });
}
