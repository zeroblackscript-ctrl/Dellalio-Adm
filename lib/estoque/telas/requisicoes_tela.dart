import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import '../importacao/planilha.dart' show lerNumeroBr;
import '../models/models.dart';
import '../services/consultas.dart';
import '../services/requisicao_service.dart';
import '../ui/kit_estoque.dart';
import '../util/datas.dart';
import '../util/qr.dart';
import '../util/quantidade.dart';
import 'dialogos.dart';

Color corSituacaoRequisicao(SituacaoRequisicao s) => switch (s) {
  SituacaoRequisicao.nova => estoqueOuro,
  SituacaoRequisicao.separando => estoqueAlerta,
  SituacaoRequisicao.pronta => estoqueOk,
  SituacaoRequisicao.entregue => estoqueNeutro,
  SituacaoRequisicao.recusada || SituacaoRequisicao.cancelada => panelSlateDim,
};

/// "12 ch", ou só o número quando é texto livre sem unidade.
String qtdItemRequisicao(ItemRequisicao i, {double? q}) {
  final v = q ?? i.quantidade;
  return i.unidade == null ? fmtNumero(v) : fmtQtd(v, i.unidade!);
}

enum _Visao { abertos, historico }

/// Pedidos de material que a produção faz pelo celular
/// (dellalio-producao.web.app): separar, entregar (comprovante de retirada)
/// ou recusar. Também cadastra quem pode pedir e o PIN de cada um.
class RequisicoesTela extends StatefulWidget {
  const RequisicoesTela({super.key});
  @override
  State<RequisicoesTela> createState() => _RequisicoesTelaState();
}

class _RequisicoesTelaState extends State<RequisicoesTela> {
  _Visao _visao = _Visao.abertos;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Requisicao>>(
      stream: Consultas.instancia.requisicoesAbertas(),
      builder: (context, snapA) {
        if (snapA.hasError) return ErroConsulta(snapA.error!);
        final abertos = snapA.data ?? const <Requisicao>[];
        final novos = abertos.where((r) => r.situacao == SituacaoRequisicao.nova).length;
        return StreamBuilder<List<MaterialEstoque>>(
          stream: Consultas.instancia.materiais(),
          builder: (context, snapM) {
            final materiais = {for (final m in snapM.data ?? const <MaterialEstoque>[]) m.id: m};
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(34, 26, 34, 34),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Cascata(
                    indice: 0,
                    child: CabecalhoPagina(
                      titulo: 'Pedidos da produção',
                      subtitulo: abertos.isEmpty
                          ? 'Nenhum pedido esperando'
                          : '${abertos.length} ${abertos.length == 1 ? 'pedido aberto' : 'pedidos abertos'}${novos > 0 ? ' · $novos ${novos == 1 ? 'novo' : 'novos'}' : ''}',
                      acoes: [
                        BotaoEstoque(
                          rotulo: 'Copiar link da produção',
                          icone: Icons.link,
                          variante: VarianteBotao.fantasma,
                          onPressed: () => copiar(context, urlProducao),
                        ),
                        BotaoEstoque(
                          rotulo: 'Pessoas e PINs',
                          icone: Icons.badge_outlined,
                          onPressed: () => abrirPessoasProducao(context),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Cascata(
                    indice: 1,
                    child: Wrap(
                      spacing: 8,
                      children: [
                        ChipFiltro(rotulo: 'Abertos', ativo: _visao == _Visao.abertos, onTap: () => setState(() => _visao = _Visao.abertos)),
                        ChipFiltro(rotulo: 'Histórico', ativo: _visao == _Visao.historico, onTap: () => setState(() => _visao = _Visao.historico)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  if (_visao == _Visao.abertos)
                    if (!snapA.hasData)
                      const Carregando()
                    else if (abertos.isEmpty)
                      Cascata(
                        indice: 2,
                        child: _Caixa(
                          child: Text(
                            'Quando alguém da produção pedir material pelo celular, o pedido aparece aqui '
                            '(e como notificação do Windows). Cadastre as pessoas em "Pessoas e PINs" e mande o link $urlProducao.',
                            style: TextStyle(color: panelSlate, height: 1.4),
                          ),
                        ),
                      )
                    else
                      for (final (i, r) in abertos.indexed)
                        Cascata(
                          indice: 2 + i,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _CartaoRequisicao(key: ValueKey(r.id), r: r, materiais: materiais),
                          ),
                        )
                  else
                    const Cascata(indice: 2, child: _Historico()),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _Caixa extends StatelessWidget {
  final Widget child;
  final Color? borda;
  const _Caixa({required this.child, this.borda});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: inkSurface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: borda ?? hairlineNavy, width: borda == null ? 1 : 1.4),
    ),
    child: child,
  );
}

class _CartaoRequisicao extends StatelessWidget {
  final Requisicao r;
  final Map<String, MaterialEstoque> materiais;
  const _CartaoRequisicao({super.key, required this.r, required this.materiais});

  @override
  Widget build(BuildContext context) {
    return _Caixa(
      borda: r.urgente ? estoqueFalta.withValues(alpha: 0.7) : (r.situacao == SituacaoRequisicao.nova ? estoqueOuro.withValues(alpha: 0.5) : null),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('nº ${r.numeroFormatado}', style: fraunces(22, cor: estoqueOuro)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(r.solicitante, style: TextStyle(color: panelIvory, fontWeight: FontWeight.w700, fontSize: 15)),
                    Text(
                      [fmtQuando(r.criadoEm), if (r.clienteNome != null) 'para ${r.clienteNome}'].join(' · '),
                      style: TextStyle(color: panelSlate, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              if (r.urgente) ...[PilulaStatus(rotulo: 'Urgente', cor: estoqueFalta), const SizedBox(width: 6)],
              PilulaStatus(rotulo: r.situacao.rotulo, cor: corSituacaoRequisicao(r.situacao)),
            ],
          ),
          const SizedBox(height: 14),
          for (final it in r.itens) _LinhaItem(it: it, m: it.materialId == null ? null : materiais[it.materialId]),
          if (r.observacao != null) ...[
            const SizedBox(height: 8),
            Text('“${r.observacao}”', style: TextStyle(color: panelSlate, fontStyle: FontStyle.italic, fontSize: 13)),
          ],
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (r.atendidoPor != null && r.situacao != SituacaoRequisicao.nova)
                Expanded(child: Text('com ${r.atendidoPor!.split(' ').first}', style: TextStyle(color: panelSlateDim, fontSize: 12))),
              BotaoEstoque(rotulo: 'Recusar', variante: VarianteBotao.fantasma, pequeno: true, onPressed: () => recusarRequisicao(context, r)),
              const SizedBox(width: 8),
              if (r.situacao == SituacaoRequisicao.nova)
                BotaoEstoque(
                  rotulo: 'Separar',
                  icone: Icons.inventory_outlined,
                  pequeno: true,
                  onPressed: () => _executar(context, () => RequisicaoService.instancia.separar(r.id), 'Pedido ${r.numeroFormatado} em separação'),
                )
              else if (r.situacao == SituacaoRequisicao.separando)
                BotaoEstoque(
                  rotulo: 'Pronto pra retirar',
                  icone: Icons.notifications_active_outlined,
                  pequeno: true,
                  onPressed: () => _executar(context, () => RequisicaoService.instancia.marcarPronta(r.id), '${r.solicitanteNome} vê que está pronto'),
                ),
              const SizedBox(width: 8),
              BotaoEstoque(
                rotulo: 'Entregar',
                icone: Icons.outbox_outlined,
                variante: VarianteBotao.principal,
                pequeno: true,
                onPressed: () => entregarRequisicao(context, r, materiais),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LinhaItem extends StatelessWidget {
  final ItemRequisicao it;
  final MaterialEstoque? m;
  const _LinhaItem({required this.it, this.m});

  @override
  Widget build(BuildContext context) {
    final semEstoque = m != null && m!.estoqueFisico < it.quantidade;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 86,
            child: Text(qtdItemRequisicao(it), style: TextStyle(color: panelIvory, fontWeight: FontWeight.w700, fontSize: 14)),
          ),
          Expanded(
            child: Text(
              it.nome,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: panelIvory, fontSize: 14),
            ),
          ),
          if (!it.doCadastro)
            PilulaStatus(rotulo: 'Fora do cadastro', cor: estoqueOuro, pequena: true)
          else if (m != null) ...[
            if (m!.local != null) Text(m!.local!, style: TextStyle(color: panelSlate, fontSize: 12.5)),
            const SizedBox(width: 12),
            Text(
              'tem ${fmtQtd(m!.estoqueFisico, m!.unidade)}',
              style: TextStyle(color: semEstoque ? estoqueFalta : panelSlateDim, fontSize: 12.5, fontWeight: semEstoque ? FontWeight.w700 : FontWeight.w400),
            ),
          ],
        ],
      ),
    );
  }
}

Future<void> _executar(BuildContext context, Future<void> Function() acao, String ok) async {
  try {
    await acao();
    if (context.mounted) avisar(context, ok);
  } catch (e) {
    if (context.mounted) avisar(context, 'Não salvou: $e', erro: true);
  }
}

Future<void> recusarRequisicao(BuildContext context, Requisicao r) async {
  final ctrl = TextEditingController();
  final motivo = await showDialog<String>(
    context: context,
    builder: (ctx) => molduraDialogo(
      titulo: 'Recusar pedido ${r.numeroFormatado}',
      subtitulo: '${r.solicitanteNome} vê o motivo no celular.',
      acoes: [
        BotaoEstoque(rotulo: 'Voltar', variante: VarianteBotao.fantasma, onPressed: () => Navigator.pop(ctx)),
        BotaoEstoque(rotulo: 'Recusar', variante: VarianteBotao.principal, onPressed: () => Navigator.pop(ctx, ctrl.text.trim())),
      ],
      child: TextField(
        controller: ctrl,
        autofocus: true,
        style: textoDialogo,
        decoration: campoDialogo('Motivo (ex.: não tem, use o MDF do cliente Silva)'),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
    ),
  ).whenComplete(ctrl.dispose);
  if (motivo == null || !context.mounted) return;
  await _executar(context, () => RequisicaoService.instancia.recusar(r.id, motivo), 'Pedido ${r.numeroFormatado} recusado');
}

/// Entrega com as quantidades conferidas: comprovante de retirada em nome
/// de quem pediu.
Future<void> entregarRequisicao(BuildContext context, Requisicao r, Map<String, MaterialEstoque> materiais) =>
    showDialog(context: context, builder: (_) => _Entregar(r: r, materiais: materiais));

class _Entregar extends StatefulWidget {
  final Requisicao r;
  final Map<String, MaterialEstoque> materiais;
  const _Entregar({required this.r, required this.materiais});
  @override
  State<_Entregar> createState() => _EntregarState();
}

class _EntregarState extends State<_Entregar> {
  late final List<TextEditingController> _qtds = [
    for (final it in widget.r.itens)
      TextEditingController(text: fmtNumero(_sugerida(it))),
  ];
  bool _salvando = false;

  /// O pedido, limitado ao que tem no físico.
  double _sugerida(ItemRequisicao it) {
    final m = it.materialId == null ? null : widget.materiais[it.materialId];
    if (m == null) return it.quantidade;
    return it.quantidade.clamp(0, m.estoqueFisico < 0 ? 0 : m.estoqueFisico).toDouble();
  }

  @override
  void dispose() {
    for (final c in _qtds) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _salvar() async {
    final q = <int, double>{};
    for (final (i, c) in _qtds.indexed) {
      final v = c.text.trim().isEmpty ? 0.0 : lerNumeroBr(c.text);
      if (v == null || v < 0) {
        avisar(context, 'Quantidade inválida em ${widget.r.itens[i].nome}', erro: true);
        return;
      }
      q[i] = v;
    }
    setState(() => _salvando = true);
    try {
      final feita = await RequisicaoService.instancia.entregar(widget.r, quantidades: q);
      if (!mounted) return;
      avisar(
        context,
        feita.comprovanteNumero == null
            ? 'Pedido ${widget.r.numeroFormatado} entregue'
            : 'Entregue · comprovante nº ${feita.comprovanteNumero.toString().padLeft(5, '0')}',
      );
      Navigator.pop(context);
    } catch (e) {
      if (mounted) avisar(context, '$e', erro: true);
      setState(() => _salvando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.r;
    return molduraDialogo(
      titulo: 'Entregar pedido ${r.numeroFormatado}',
      subtitulo: 'Sai do estoque num comprovante de retirada em nome de ${r.solicitante}. '
          'Ajuste o que realmente foi entregue (0 = não foi).',
      largura: 620,
      acoes: [
        BotaoEstoque(rotulo: 'Cancelar', variante: VarianteBotao.fantasma, onPressed: () => Navigator.pop(context)),
        BotaoEstoque(rotulo: 'Entregar', icone: Icons.outbox_outlined, variante: VarianteBotao.principal, carregando: _salvando, onPressed: _salvar),
      ],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, it) in r.itens.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(it.nome, style: TextStyle(color: panelIvory, fontWeight: FontWeight.w600, fontSize: 13.5)),
                          Text(
                            [
                              'pediu ${qtdItemRequisicao(it)}',
                              if (widget.materiais[it.materialId] case final m?) 'tem ${fmtQtd(m.estoqueFisico, m.unidade)}${m.local == null ? '' : ' em ${m.local}'}',
                              if (!it.doCadastro) 'fora do cadastro: não mexe no estoque',
                            ].join(' · '),
                            style: TextStyle(color: panelSlateDim, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 130,
                      child: TextField(
                        controller: _qtds[i],
                        style: textoDialogo,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: campoDialogo('Entregue', sufixo: it.unidade?.sigla),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Historico extends StatelessWidget {
  const _Historico();

  @override
  Widget build(BuildContext context) {
    final desde = DateTime.now().subtract(const Duration(days: 90));
    return StreamBuilder<List<Requisicao>>(
      stream: Consultas.instancia.requisicoes(desde: desde),
      builder: (context, snap) {
        if (snap.hasError) return ErroConsulta(snap.error!);
        if (!snap.hasData) return const Carregando();
        final l = snap.data!;
        const flex = [7, 11, 16, 14, 30, 12, 10];
        Widget cab(String t) => RotuloCaixaAlta(t, cor: panelSlateDim);
        return Container(
          decoration: BoxDecoration(
            color: inkSurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: hairlineNavy),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                child: Row(
                  children: [
                    for (final (i, t) in const ['Nº', 'Data', 'Quem pediu', 'Cliente', 'Itens', 'Situação', 'Comprov.'].indexed)
                      Expanded(flex: flex[i], child: cab(t)),
                  ],
                ),
              ),
              if (l.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('Nenhum pedido nos últimos 90 dias.', style: TextStyle(color: panelSlate)),
                ),
              for (final r in l)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(border: Border(top: BorderSide(color: hairlineNavy))),
                  child: Row(
                    children: [
                      Expanded(flex: flex[0], child: Text(r.numeroFormatado, style: TextStyle(color: panelIvory, fontWeight: FontWeight.w600, fontSize: 13))),
                      Expanded(flex: flex[1], child: Text(fmtDiaHora(r.criadoEm), style: TextStyle(color: panelSlateDim, fontSize: 12.5))),
                      Expanded(flex: flex[2], child: Text(r.solicitanteNome, overflow: TextOverflow.ellipsis, style: TextStyle(color: panelIvory, fontSize: 13))),
                      Expanded(flex: flex[3], child: Text(r.clienteNome ?? '—', overflow: TextOverflow.ellipsis, style: TextStyle(color: panelSlate, fontSize: 13))),
                      Expanded(
                        flex: flex[4],
                        child: Text(
                          r.itens.map((i) => '${qtdItemRequisicao(i, q: i.quantidadeEntregue)} ${i.nome}').join(', '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: panelSlate, fontSize: 12.5),
                        ),
                      ),
                      Expanded(
                        flex: flex[5],
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Tooltip(
                            message: r.motivoRecusa ?? '',
                            child: PilulaStatus(rotulo: r.situacao.rotulo, cor: corSituacaoRequisicao(r.situacao), pequena: true),
                          ),
                        ),
                      ),
                      Expanded(
                        flex: flex[6],
                        child: r.comprovanteId == null
                            ? Text('—', style: TextStyle(color: panelSlateDim))
                            : InkWell(
                                onTap: () => abrirComprovante(context, r.comprovanteId!),
                                child: Text(
                                  (r.comprovanteNumero ?? 0).toString().padLeft(5, '0'),
                                  style: TextStyle(color: estoqueOuro, fontSize: 13, decoration: TextDecoration.underline, decorationColor: estoqueOuro),
                                ),
                              ),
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

// ======================================================== pessoas e PINs

Future<void> abrirPessoasProducao(BuildContext context) => showDialog(context: context, builder: (_) => const _Pessoas());

class _Pessoas extends StatefulWidget {
  const _Pessoas();
  @override
  State<_Pessoas> createState() => _PessoasState();
}

class _PessoasState extends State<_Pessoas> {
  final _nome = TextEditingController();
  final _funcao = TextEditingController();
  final _pin = TextEditingController();
  bool _salvando = false;

  @override
  void dispose() {
    for (final c in [_nome, _funcao, _pin]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _criar() async {
    setState(() => _salvando = true);
    try {
      await RequisicaoService.instancia.criarPessoa(nome: _nome.text, funcao: _funcao.text, pin: _pin.text);
      if (!mounted) return;
      avisar(context, '${_nome.text.trim()} pode pedir material com o PIN ${_pin.text.trim()}');
      _nome.clear();
      _funcao.clear();
      _pin.clear();
    } catch (e) {
      if (mounted) avisar(context, '$e', erro: true);
    }
    if (mounted) setState(() => _salvando = false);
  }

  Future<void> _trocarPin(PessoaProducao p) async {
    final ctrl = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      builder: (ctx) => molduraDialogo(
        titulo: 'Novo PIN de ${p.nome}',
        acoes: [
          BotaoEstoque(rotulo: 'Cancelar', variante: VarianteBotao.fantasma, onPressed: () => Navigator.pop(ctx)),
          BotaoEstoque(rotulo: 'Salvar', variante: VarianteBotao.principal, onPressed: () => Navigator.pop(ctx, ctrl.text.trim())),
        ],
        child: TextField(
          controller: ctrl,
          autofocus: true,
          style: textoDialogo,
          maxLength: 4,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: campoDialogo('PIN (4 números)'),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
      ),
    ).whenComplete(ctrl.dispose);
    if (pin == null || !mounted) return;
    await _executar(context, () => RequisicaoService.instancia.trocarPin(p.id, pin), 'PIN de ${p.nome} trocado');
  }

  @override
  Widget build(BuildContext context) {
    return molduraDialogo(
      titulo: 'Pessoas da produção',
      subtitulo: 'Quem pode pedir material em $urlProducao. Cada um entra com o nome e o PIN.',
      largura: 640,
      acoes: [BotaoEstoque(rotulo: 'Fechar', variante: VarianteBotao.fantasma, onPressed: () => Navigator.pop(context))],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: TextField(controller: _nome, style: textoDialogo, textCapitalization: TextCapitalization.words, decoration: campoDialogo('Nome')),
              ),
              const SizedBox(width: 8),
              Expanded(flex: 2, child: TextField(controller: _funcao, style: textoDialogo, decoration: campoDialogo('Função (opcional)'))),
              const SizedBox(width: 8),
              SizedBox(
                width: 96,
                child: TextField(
                  controller: _pin,
                  style: textoDialogo,
                  maxLength: 4,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: campoDialogo('PIN').copyWith(counterText: ''),
                  onSubmitted: (_) => _criar(),
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: BotaoEstoque(rotulo: 'Adicionar', icone: Icons.add, variante: VarianteBotao.principal, carregando: _salvando, onPressed: _criar),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Flexible(
            child: StreamBuilder<List<PessoaProducao>>(
              stream: Consultas.instancia.pessoasProducao(incluirInativos: true),
              builder: (context, snap) {
                if (!snap.hasData) return const Carregando();
                final l = snap.data!;
                if (l.isEmpty) return Text('Ninguém cadastrado ainda.', style: TextStyle(color: panelSlate));
                return ListView.separated(
                  shrinkWrap: true,
                  itemCount: l.length,
                  separatorBuilder: (_, _) => Divider(color: hairlineNavy, height: 1),
                  itemBuilder: (context, i) {
                    final p = l[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              [p.nome, ?p.funcao].join(' · '),
                              style: TextStyle(color: p.ativo ? panelIvory : panelSlateDim, fontSize: 14, decoration: p.ativo ? null : TextDecoration.lineThrough),
                            ),
                          ),
                          BotaoEstoque(rotulo: 'Trocar PIN', pequeno: true, variante: VarianteBotao.fantasma, onPressed: () => _trocarPin(p)),
                          const SizedBox(width: 6),
                          BotaoEstoque(
                            rotulo: p.ativo ? 'Desativar' : 'Reativar',
                            pequeno: true,
                            variante: VarianteBotao.fantasma,
                            onPressed: () => _executar(
                              context,
                              () => RequisicaoService.instancia.ativarPessoa(p.id, !p.ativo),
                              p.ativo ? '${p.nome} não entra mais' : '${p.nome} voltou',
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
