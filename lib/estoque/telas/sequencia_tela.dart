import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../models/models.dart';
import '../services/consultas.dart';
import '../services/lista_service.dart';
import '../services/sequencia_service.dart';
import '../ui/kit_estoque.dart';
import '../util/datas.dart';
import '../util/quantidade.dart';
import 'dialogos.dart';
import 'nav_cerebro.dart';

Color corProntidao(ProntidaoCorte p) => switch (p) {
  ProntidaoCorte.pronto => estoqueOk,
  ProntidaoCorte.aguardandoCompra => estoqueFalta,
  ProntidaoCorte.conferir => estoqueOuro,
  ProntidaoCorte.semLista || ProntidaoCorte.baixado => estoqueNeutro,
};

/// "atrasado 2 dias", "vence hoje", "em 5 dias", "12 dez".
(String, Color)? textoPrazo(ItemSequencia s) {
  final d = s.diasParaPrazo();
  if (d == null) return null;
  if (d < 0) return ('atrasado ${-d} ${-d == 1 ? 'dia' : 'dias'}', estoqueFalta);
  if (d == 0) return ('entrega hoje', estoqueFalta);
  if (d <= 3) return ('entrega em $d ${d == 1 ? 'dia' : 'dias'}', estoqueAlerta);
  return ('entrega ${fmtQuando(s.prazo, comHora: false)}', panelSlate);
}

/// Sequência de clientes da CNC router: quem está na máquina, a ordem dos
/// próximos (arrastar para mudar) e os projetos que ainda não entraram.
class SequenciaTela extends StatefulWidget {
  const SequenciaTela({super.key});
  @override
  State<SequenciaTela> createState() => _SequenciaTelaState();
}

class _SequenciaTelaState extends State<SequenciaTela> {
  /// Ordem recém-arrastada, até o Firestore confirmar.
  List<String>? _ordemLocal;

  List<ItemSequencia> _aplicarOrdemLocal(List<ItemSequencia> fila) {
    final local = _ordemLocal;
    if (local == null) return fila;
    final pos = {for (final (i, id) in local.indexed) id: i};
    return [...fila]..sort((a, b) => (pos[a.id] ?? 9999).compareTo(pos[b.id] ?? 9999));
  }

  Future<void> _reordenar(List<ItemSequencia> fila, int de, int para) async {
    // `onReorderItem` já desconta o item removido de `para`.
    final ids = fila.map((i) => i.id).toList();
    ids.insert(para, ids.removeAt(de));
    setState(() => _ordemLocal = ids);
    try {
      await SequenciaService.instancia.reordenar(ids);
    } catch (e) {
      if (mounted) avisar(context, 'Ordem não salva: $e', erro: true);
    }
    if (mounted) setState(() => _ordemLocal = null);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<ItemSequencia>>(
      stream: Consultas.instancia.sequenciaAberta(),
      builder: (context, snapS) {
        if (snapS.hasError) return ErroConsulta(snapS.error!);
        return StreamBuilder<List<ListaCorte>>(
          stream: Consultas.instancia.listasAtivas(),
          builder: (context, snapL) {
            if (!snapS.hasData) return const Carregando();
            final abertos = snapS.data!;
            final ativas = {for (final l in snapL.data ?? const <ListaCorte>[]) l.id: l};
            final cortando = abertos.where((i) => i.situacao == SituacaoCorte.cortando).toList();
            final fila = _aplicarOrdemLocal(abertos.where((i) => i.situacao == SituacaoCorte.fila).toList());
            final ligadas = {for (final i in abertos) ...i.listaIds};
            final fora = ativas.values.where((l) => !ligadas.contains(l.id)).toList();
            final proximo = fila.firstOrNull;

            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(34, 26, 34, 34),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Cascata(
                    indice: 0,
                    child: CabecalhoPagina(
                      titulo: 'Sequência CNC',
                      subtitulo: [
                        '${fila.length} na fila',
                        if (cortando.isNotEmpty) '${cortando.length} na máquina',
                        if (proximo != null) 'próximo: ${proximo.clienteNome}',
                      ].join(' · '),
                      acoes: [
                        BotaoEstoque(
                          rotulo: 'Adicionar cliente',
                          icone: Icons.add,
                          variante: VarianteBotao.principal,
                          onPressed: () => editarItemSequencia(context, ativas: ativas.values.toList()),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  if (cortando.isNotEmpty) ...[
                    Cascata(indice: 1, child: RotuloCaixaAlta('Na máquina agora', cor: estoqueOuro)),
                    const SizedBox(height: 10),
                    for (final (i, s) in cortando.indexed)
                      Cascata(
                        indice: 2 + i,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _CartaoCortando(item: s, ativas: ativas),
                        ),
                      ),
                    const SizedBox(height: 14),
                  ],
                  Cascata(
                    indice: 3,
                    child: Row(
                      children: [
                        RotuloCaixaAlta('Fila', cor: panelSlateDim),
                        const SizedBox(width: 10),
                        if (fila.length > 1)
                          Text('arraste pela alça para mudar a ordem', style: TextStyle(color: panelSlateDim, fontSize: 12)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Cascata(
                    indice: 4,
                    child: fila.isEmpty
                        ? _Vazio(
                            texto: cortando.isEmpty
                                ? 'Ninguém na fila. Adicione um cliente ou ponha um projeto abaixo na sequência.'
                                : 'Ninguém esperando depois de quem está na máquina.',
                          )
                        : Container(
                            decoration: BoxDecoration(
                              color: inkSurface,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: hairlineNavy),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: ReorderableListView(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              buildDefaultDragHandles: false,
                              onReorderItem: (de, para) => _reordenar(fila, de, para),
                              children: [
                                for (final (i, s) in fila.indexed)
                                  _LinhaFila(
                                    key: ValueKey(s.id),
                                    item: s,
                                    posicao: i,
                                    total: fila.length,
                                    ativas: ativas,
                                    algumCortando: cortando.isNotEmpty,
                                  ),
                              ],
                            ),
                          ),
                  ),
                  if (fora.isNotEmpty) ...[
                    const SizedBox(height: 26),
                    Cascata(
                      indice: 5,
                      child: Row(
                        children: [
                          RotuloCaixaAlta('Projetos fora da sequência', cor: panelSlateDim),
                          const Spacer(),
                          BotaoEstoque(
                            rotulo: 'Pôr todos na fila',
                            pequeno: true,
                            variante: VarianteBotao.fantasma,
                            onPressed: () => _porNaFila(context, fora),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Cascata(indice: 6, child: _ForaDaSequencia(listas: fora)),
                  ],
                  const SizedBox(height: 26),
                  Cascata(indice: 7, child: RotuloCaixaAlta('Cortados', cor: panelSlateDim)),
                  const SizedBox(height: 10),
                  const Cascata(indice: 8, child: _Cortados()),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

Future<void> _porNaFila(BuildContext context, List<ListaCorte> listas) async {
  try {
    for (final l in [...listas]..sort(Consultas.porChegada)) {
      await SequenciaService.instancia.adicionarLista(l);
    }
    if (context.mounted) avisar(context, listas.length == 1 ? '${listas.first.titulo} entrou na fila' : '${listas.length} projetos entraram na fila');
  } catch (e) {
    if (context.mounted) avisar(context, 'Não entrou na fila: $e', erro: true);
  }
}

class _Vazio extends StatelessWidget {
  final String texto;
  const _Vazio({required this.texto});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: inkSurface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: hairlineNavy),
    ),
    child: Text(texto, style: TextStyle(color: panelSlate)),
  );
}

/// Linha "Rodrigues · Cozinha" + pílulas de prontidão, prazo e urgente.
class _Identificacao extends StatelessWidget {
  final ItemSequencia item;
  final Map<String, ListaCorte> ativas;
  final double tamanho;
  const _Identificacao({required this.item, required this.ativas, this.tamanho = 15});

  @override
  Widget build(BuildContext context) {
    final p = ProntidaoCorte.de(item, ativas);
    final prazo = textoPrazo(item);
    final ligadas = item.listaIds.map((id) => ativas[id]).whereType<ListaCorte>().toList();
    final faltas = ligadas.fold<int>(0, (s, l) => s + l.resumo.falta + l.resumo.parcial);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                item.clienteNome,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: panelIvory, fontWeight: FontWeight.w700, fontSize: tamanho),
              ),
            ),
            if (item.projetoNome != null)
              Flexible(
                child: Text(
                  '  ·  ${item.projetoNome}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: panelSlate, fontSize: tamanho - 1.5),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (item.urgente) PilulaStatus(rotulo: 'Urgente', cor: estoqueFalta, pequena: true),
            PilulaStatus(
              rotulo: p == ProntidaoCorte.aguardandoCompra && faltas > 0 ? '${p.rotulo} ($faltas)' : p.rotulo,
              cor: corProntidao(p),
              pequena: true,
            ),
            if (prazo != null) PilulaStatus(rotulo: prazo.$1, cor: prazo.$2, pequena: true),
            if (item.listaIds.length > 1) Text('${item.listaIds.length} listas', style: TextStyle(color: panelSlateDim, fontSize: 12)),
            if (item.observacao != null)
              Text(item.observacao!, overflow: TextOverflow.ellipsis, style: TextStyle(color: panelSlate, fontSize: 12.5)),
          ],
        ),
      ],
    );
  }
}

class _CartaoCortando extends StatelessWidget {
  final ItemSequencia item;
  final Map<String, ListaCorte> ativas;
  const _CartaoCortando({required this.item, required this.ativas});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 16, 18),
      decoration: BoxDecoration(
        color: inkSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: estoqueOuro.withValues(alpha: 0.6), width: 1.4),
      ),
      child: Row(
        children: [
          AnelPulsante(
            cor: estoqueOuro,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: estoqueOuro.withValues(alpha: 0.14), shape: BoxShape.circle),
              child: Icon(Icons.precision_manufacturing_outlined, color: estoqueOuro),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Identificacao(item: item, ativas: ativas, tamanho: 18),
                const SizedBox(height: 6),
                Text('na máquina desde ${fmtDiaHora(item.iniciadoEm)}', style: TextStyle(color: panelSlateDim, fontSize: 12)),
              ],
            ),
          ),
          BotaoEstoque(
            rotulo: 'Voltar pra fila',
            variante: VarianteBotao.fantasma,
            pequeno: true,
            onPressed: () => _executar(context, () => SequenciaService.instancia.voltarParaFila(item.id), '${item.clienteNome} voltou pra fila'),
          ),
          const SizedBox(width: 8),
          BotaoEstoque(
            rotulo: 'Cortado',
            icone: Icons.check,
            variante: VarianteBotao.principal,
            onPressed: () => concluirCorte(context, item, ativas),
          ),
          _MenuItem(item: item, ativas: ativas),
        ],
      ),
    );
  }
}

class _LinhaFila extends StatelessWidget {
  final ItemSequencia item;
  final int posicao;
  final int total;
  final Map<String, ListaCorte> ativas;
  final bool algumCortando;
  const _LinhaFila({
    super.key,
    required this.item,
    required this.posicao,
    required this.total,
    required this.ativas,
    required this.algumCortando,
  });

  @override
  Widget build(BuildContext context) {
    final primeiro = posicao == 0;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => editarItemSequencia(context, item: item, ativas: ativas.values.toList()),
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 12, 12, 12),
          decoration: BoxDecoration(
            border: posicao == 0 ? null : Border(top: BorderSide(color: hairlineNavy)),
          ),
          child: Row(
            children: [
              ReorderableDragStartListener(
                index: posicao,
                child: MouseRegion(
                  cursor: SystemMouseCursors.grab,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                    child: Icon(Icons.drag_indicator, color: panelSlateDim, size: 20),
                  ),
                ),
              ),
              SizedBox(
                width: 44,
                child: Text(
                  '${posicao + 1}º',
                  textAlign: TextAlign.center,
                  style: fraunces(22, cor: primeiro ? estoqueOuro : panelSlate),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: _Identificacao(item: item, ativas: ativas)),
              IconButton(
                tooltip: 'Subir',
                onPressed: primeiro ? null : () => _executar(context, () => SequenciaService.instancia.mover(item.id, -1), null),
                icon: Icon(Icons.arrow_upward, size: 18, color: primeiro ? panelSlateDim.withValues(alpha: 0.4) : panelSlate),
              ),
              IconButton(
                tooltip: 'Descer',
                onPressed: posicao == total - 1 ? null : () => _executar(context, () => SequenciaService.instancia.mover(item.id, 1), null),
                icon: Icon(Icons.arrow_downward, size: 18, color: posicao == total - 1 ? panelSlateDim.withValues(alpha: 0.4) : panelSlate),
              ),
              const SizedBox(width: 6),
              BotaoEstoque(
                rotulo: 'Pôr na máquina',
                icone: Icons.play_arrow_rounded,
                pequeno: true,
                variante: primeiro && !algumCortando ? VarianteBotao.principal : VarianteBotao.secundario,
                onPressed: () => _executar(context, () => SequenciaService.instancia.iniciar(item.id), '${item.clienteNome} está na máquina'),
              ),
              _MenuItem(item: item, ativas: ativas),
            ],
          ),
        ),
      ),
    );
  }
}

class _MenuItem extends StatelessWidget {
  final ItemSequencia item;
  final Map<String, ListaCorte> ativas;
  const _MenuItem({required this.item, required this.ativas});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Mais',
      color: inkSurface2,
      icon: Icon(Icons.more_vert, size: 18, color: panelSlate),
      onSelected: (v) async {
        switch (v) {
          case 'editar':
            await editarItemSequencia(context, item: item, ativas: ativas.values.toList());
          case 'cortado':
            await concluirCorte(context, item, ativas);
          case 'lista':
            final id = item.listaIds.firstWhere((id) => ativas.containsKey(id), orElse: () => item.listaIds.first);
            NavCerebro.ler(context).abrirLista(id);
          case 'topo':
            await _executar(context, () => SequenciaService.instancia.mover(item.id, -999), '${item.clienteNome} é o próximo');
          case 'remover':
            final ok = await perguntar(
              context,
              titulo: 'Tirar da sequência',
              texto: 'Tirar ${item.titulo} da fila da CNC? As listas de corte e reservas continuam como estão.',
              sim: 'Tirar',
              perigo: true,
            );
            if (ok == true && context.mounted) {
              await _executar(context, () => SequenciaService.instancia.remover(item.id), 'Saiu da sequência');
            }
        }
      },
      itemBuilder: (_) => [
        _item('editar', Icons.edit_outlined, 'Editar'),
        if (item.situacao == SituacaoCorte.fila) _item('topo', Icons.vertical_align_top, 'Passar para o próximo'),
        if (item.situacao == SituacaoCorte.fila) _item('cortado', Icons.check, 'Marcar como cortado'),
        if (item.listaIds.isNotEmpty) _item('lista', Icons.description_outlined, 'Abrir lista de corte'),
        _item('remover', Icons.delete_outline, 'Tirar da sequência'),
      ],
    );
  }
}

PopupMenuItem<String> _item(String v, IconData i, String t) => PopupMenuItem(
  value: v,
  child: Row(
    children: [
      Icon(i, size: 16, color: panelSlate),
      const SizedBox(width: 10),
      Text(t, style: TextStyle(color: panelIvory, fontSize: 13.5)),
    ],
  ),
);

Future<void> _executar(BuildContext context, Future<void> Function() acao, String? ok) async {
  try {
    await acao();
    if (ok != null && context.mounted) avisar(context, ok);
  } catch (e) {
    if (context.mounted) avisar(context, 'Não salvou: $e', erro: true);
  }
}

/// "Cortado": confirma, pergunta das faltas (uma vez para todas as listas)
/// e dá baixa.
Future<void> concluirCorte(BuildContext context, ItemSequencia item, Map<String, ListaCorte> ativas) async {
  final ligadas = item.listaIds.map((id) => ativas[id]).whereType<ListaCorte>().toList();
  final ok = await perguntar(
    context,
    titulo: '${item.clienteNome} cortado',
    texto: ligadas.isEmpty
        ? 'Marcar ${item.titulo} como cortado? Não há lista com material reservado ligada, então nada sai do estoque.'
        : 'Marcar ${item.titulo} como cortado? O material reservado de ${ligadas.length == 1 ? 'uma lista' : '${ligadas.length} listas'} sai do estoque como produção.',
    sim: ligadas.isEmpty ? 'Marcar cortado' : 'Dar baixa',
  );
  if (ok != true || !context.mounted) return;
  var porFora = false;
  final faltas = [for (final l in ligadas) ...ListaService.faltasPendentes(l)];
  if (faltas.isNotEmpty) {
    final r = await perguntar(
      context,
      titulo: 'Faltava material',
      texto: 'Faltavam ${faltas.length} ${faltas.length == 1 ? 'item' : 'itens'} '
          '(${faltas.take(6).map((i) => '${fmtNumero(i.qtdFaltante)} ${i.unidade?.sigla ?? ''} ${i.materialNome ?? i.descricaoOriginal}').join(', ')}'
          '${faltas.length > 6 ? '…' : ''}). Foram comprados por fora?',
      sim: 'Sim, comprados por fora',
      nao: 'Não',
    );
    if (r == null || !context.mounted) return;
    porFora = r;
  }
  await _executar(
    context,
    () => SequenciaService.instancia.concluir(item.id, compradoPorFora: porFora),
    ligadas.isEmpty ? '${item.clienteNome} cortado' : 'Baixa feita: ${item.clienteNome}',
  );
}

class _ForaDaSequencia extends StatelessWidget {
  final List<ListaCorte> listas;
  const _ForaDaSequencia({required this.listas});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: inkSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: hairlineNavy),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (i, l) in listas.indexed)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              decoration: BoxDecoration(border: i == 0 ? null : Border(top: BorderSide(color: hairlineNavy))),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l.titulo, overflow: TextOverflow.ellipsis, style: TextStyle(color: panelIvory, fontWeight: FontWeight.w600, fontSize: 13.5)),
                        Text('chegou ${fmtQuando(l.criadoEm)}', style: TextStyle(color: panelSlateDim, fontSize: 12)),
                      ],
                    ),
                  ),
                  PilulaStatus(rotulo: l.status.rotulo, cor: corStatusLista(l.status), pequena: true),
                  const SizedBox(width: 10),
                  BotaoEstoque(rotulo: 'Abrir', variante: VarianteBotao.fantasma, pequeno: true, onPressed: () => NavCerebro.ler(context).abrirLista(l.id)),
                  const SizedBox(width: 6),
                  BotaoEstoque(rotulo: 'Pôr na fila', icone: Icons.playlist_add, pequeno: true, onPressed: () => _porNaFila(context, [l])),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Cortados extends StatelessWidget {
  const _Cortados();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<ItemSequencia>>(
      stream: Consultas.instancia.sequenciaCortados(limite: 15),
      builder: (context, snap) {
        final l = snap.data ?? const <ItemSequencia>[];
        if (!snap.hasData) return const Carregando();
        if (l.isEmpty) return const _Vazio(texto: 'Os clientes cortados aparecem aqui.');
        return Container(
          decoration: BoxDecoration(
            color: inkSurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: hairlineNavy),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (i, s) in l.indexed)
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 9, 8, 9),
                  decoration: BoxDecoration(border: i == 0 ? null : Border(top: BorderSide(color: hairlineNavy))),
                  child: Row(
                    children: [
                      Icon(Icons.check_circle_outline, size: 18, color: estoqueOk),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(s.titulo, overflow: TextOverflow.ellipsis, style: TextStyle(color: panelIvory, fontSize: 13.5)),
                      ),
                      Text(
                        [fmtDiaHora(s.cortadoEm), if (s.cortadoPor != null) s.cortadoPor!.split(' ').first].join(' · '),
                        style: TextStyle(color: panelSlateDim, fontSize: 12.5),
                      ),
                      const SizedBox(width: 6),
                      PopupMenuButton<String>(
                        tooltip: 'Mais',
                        color: inkSurface2,
                        icon: Icon(Icons.more_vert, size: 18, color: panelSlate),
                        onSelected: (_) => _executar(context, () => SequenciaService.instancia.reabrir(s.id), '${s.clienteNome} voltou pra fila'),
                        itemBuilder: (_) => [_item('reabrir', Icons.undo, 'Voltar pra fila (marcado por engano)')],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

// ================================================================ diálogo

/// Cria ([item] nulo) ou edita um cliente da sequência.
Future<void> editarItemSequencia(BuildContext context, {ItemSequencia? item, required List<ListaCorte> ativas}) =>
    showDialog(context: context, builder: (_) => _EditarItem(item: item, ativas: ativas));

class _EditarItem extends StatefulWidget {
  final ItemSequencia? item;
  final List<ListaCorte> ativas;
  const _EditarItem({this.item, required this.ativas});
  @override
  State<_EditarItem> createState() => _EditarItemState();
}

class _EditarItemState extends State<_EditarItem> {
  late final _cliente = TextEditingController(text: widget.item?.clienteNome ?? '');
  late final _projeto = TextEditingController(text: widget.item?.projetoNome ?? '');
  late final _obs = TextEditingController(text: widget.item?.observacao ?? '');
  late DateTime? _prazo = widget.item?.prazo;
  late bool _urgente = widget.item?.urgente ?? false;
  late final Set<String> _listas = {...?widget.item?.listaIds};
  bool _noInicio = false;
  bool _salvando = false;

  @override
  void dispose() {
    for (final c in [_cliente, _projeto, _obs]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _escolherPrazo() async {
    final hoje = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _prazo ?? hoje.add(const Duration(days: 7)),
      firstDate: DateTime(hoje.year - 1),
      lastDate: DateTime(hoje.year + 2),
      helpText: 'Data de entrega',
    );
    if (d != null) setState(() => _prazo = d);
  }

  Future<void> _salvar() async {
    setState(() => _salvando = true);
    try {
      final item = widget.item;
      if (item == null) {
        await SequenciaService.instancia.adicionar(
          clienteNome: _cliente.text,
          projetoNome: _projeto.text,
          listaIds: _listas.toList(),
          prazo: _prazo,
          observacao: _obs.text,
          urgente: _urgente,
          noInicio: _noInicio,
        );
      } else {
        await SequenciaService.instancia.editar(
          item.id,
          clienteNome: _cliente.text,
          projetoNome: _projeto.text,
          prazo: _prazo,
          observacao: _obs.text,
          urgente: _urgente,
          listaIds: _listas.toList(),
        );
      }
      if (!mounted) return;
      avisar(context, item == null ? '${_cliente.text.trim()} entrou na fila' : 'Salvo');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) avisar(context, 'Não salvou: $e', erro: true);
      setState(() => _salvando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final novo = widget.item == null;
    // Listas que dá pra ligar: as ativas + as que já estavam ligadas.
    final opcoes = widget.ativas;
    return molduraDialogo(
      titulo: novo ? 'Adicionar cliente à fila' : 'Editar ${widget.item!.clienteNome}',
      subtitulo: novo ? 'Entra no fim da fila. Ligue as listas de corte para a baixa sair sozinha no "Cortado".' : null,
      largura: 600,
      acoes: [
        BotaoEstoque(rotulo: 'Cancelar', variante: VarianteBotao.fantasma, onPressed: () => Navigator.pop(context)),
        BotaoEstoque(rotulo: novo ? 'Pôr na fila' : 'Salvar', variante: VarianteBotao.principal, icone: Icons.check, carregando: _salvando, onPressed: _salvar),
      ],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _cliente,
                    autofocus: novo,
                    style: textoDialogo,
                    textCapitalization: TextCapitalization.words,
                    decoration: campoDialogo('Cliente'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(child: TextField(controller: _projeto, style: textoDialogo, decoration: campoDialogo('Ambientes (opcional)'))),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: BotaoEstoque(
                    rotulo: _prazo == null ? 'Data de entrega (opcional)' : 'Entrega: ${fmtExtenso(_prazo!)}',
                    icone: Icons.event_outlined,
                    onPressed: _escolherPrazo,
                  ),
                ),
                if (_prazo != null)
                  IconButton(
                    tooltip: 'Tirar data',
                    onPressed: () => setState(() => _prazo = null),
                    icon: Icon(Icons.close, size: 18, color: panelSlate),
                  ),
                const SizedBox(width: 10),
                ChipFiltro(rotulo: 'Urgente', ativo: _urgente, onTap: () => setState(() => _urgente = !_urgente)),
                if (novo) ...[
                  const SizedBox(width: 8),
                  ChipFiltro(rotulo: 'Furar a fila', ativo: _noInicio, onTap: () => setState(() => _noInicio = !_noInicio)),
                ],
              ],
            ),
            const SizedBox(height: 12),
            TextField(controller: _obs, style: textoDialogo, decoration: campoDialogo('Observação (ex.: cor, chapa especial)')),
            if (opcoes.isNotEmpty) ...[
              const SizedBox(height: 18),
              RotuloCaixaAlta('Listas de corte deste cliente', cor: panelSlateDim),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final l in opcoes)
                    ChipFiltro(
                      rotulo: l.titulo,
                      ativo: _listas.contains(l.id),
                      onTap: () => setState(() {
                        if (!_listas.remove(l.id)) {
                          _listas.add(l.id);
                          if (_cliente.text.trim().isEmpty && l.clienteNome != null) _cliente.text = l.clienteNome!;
                        }
                      }),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
