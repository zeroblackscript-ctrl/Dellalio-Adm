import 'package:DELLALIO/estoque/models/models.dart';
import 'package:DELLALIO/estoque/services/cadastro_service.dart';
import 'package:DELLALIO/estoque/services/estoque_service.dart';
import 'package:DELLALIO/estoque/services/responsavel.dart';
import 'package:DELLALIO/estoque/services/saldo.dart';
import 'package:DELLALIO/estoque/util/margem.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => MargemSeguranca.percentual = 0.05);
  tearDown(() => MargemSeguranca.percentual = 0.05);

  test('5% do físico, unidade inteira arredonda pra cima', () {
    expect(MargemSeguranca.de(18, UnidadeEstoque.ch), 1);
    expect(MargemSeguranca.de(40, UnidadeEstoque.ch), 2);
    expect(MargemSeguranca.de(4, UnidadeEstoque.ch), 1);
    expect(MargemSeguranca.de(64, UnidadeEstoque.un), 4);
    expect(MargemSeguranca.de(260, UnidadeEstoque.m), 13);
    expect(MargemSeguranca.de(10, UnidadeEstoque.m), 0.5);
    expect(MargemSeguranca.de(0, UnidadeEstoque.ch), 0);
    expect(MargemSeguranca.rotulo, '5%');
  });

  test('disponível desconta a margem e o reservado', () {
    const m = MaterialEstoque(
      id: 'b', nome: 'MDF', categoria: CategoriaMaterial.chapa, unidade: UnidadeEstoque.ch,
      estoqueFisico: 18, estoqueReservado: 4,
    );
    expect(m.margem, 1);
    expect(m.disponivel, 13);
    const cheio = MaterialEstoque(
      id: 'c', nome: 'MDF', categoria: CategoriaMaterial.chapa, unidade: UnidadeEstoque.ch,
      estoqueFisico: 18, estoqueReservado: 18,
    );
    expect(cheio.disponivel, 0, reason: 'nunca negativo');
  });

  test('reserva não come a margem', () {
    const c = CalculoSaldo(fisico: 20, reservado: 0, custoMedio: 0, unidade: UnidadeEstoque.ch);
    final r = c.reservar(25);
    expect(r.efetiva, 19);
    expect(r.reservado, 19);
  });

  test('margem 0 desliga', () {
    MargemSeguranca.percentual = 0;
    const c = CalculoSaldo(fisico: 20, reservado: 0, custoMedio: 0, unidade: UnidadeEstoque.ch);
    expect(c.reservar(25).efetiva, 20);
  });

  test('saída física pode usar a margem (é a reserva pra imprevisto)', () {
    const c = CalculoSaldo(fisico: 20, reservado: 0, custoMedio: 0, unidade: UnidadeEstoque.ch);
    expect(c.saida(20).efetiva, 20);
  });

  test('lista grande vira falta e mantém a margem no galpão', () async {
    Responsavel.fixoParaTeste = const Responsavel('k', 'Kauan');
    addTearDown(() => Responsavel.fixoParaTeste = null);
    final db = FakeFirebaseFirestore();
    await db.collection('materiais').doc('b').set(const MaterialEstoque(
      id: 'b', nome: 'MDF', categoria: CategoriaMaterial.chapa, unidade: UnidadeEstoque.ch, estoqueFisico: 10,
    ).toMap());
    final reservou = await EstoqueService(db: db).reservar(materialId: 'b', quantidadeDesejada: 10, listaCorteId: 'l');
    expect(reservou, 9);
    final m = MaterialEstoque.fromFirestore(await db.collection('materiais').doc('b').get());
    expect(m.estoqueReservado, 9);
    expect(m.disponivel, 0);
  });

  test('margem salva na config vale pra quem ouve', () async {
    final db = FakeFirebaseFirestore();
    final svc = CadastroService(db: db);
    await svc.salvarMargem(0.1);
    MargemSeguranca.percentual = 0.05;
    await svc.carregarConfig();
    expect(MargemSeguranca.percentual, 0.1);
    expect(() => svc.salvarMargem(0.6), throwsArgumentError);
  });
}
