import 'dart:convert';
import 'dart:io';

import 'package:csv/csv.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../models/models.dart';
import '../services/consultas.dart';
import '../services/ferramenta_service.dart';
import '../ui/kit_estoque.dart';
import '../util/datas.dart';
import '../util/normalizar.dart';
import 'dialogos.dart';

Color corSituacaoFerramenta(SituacaoFerramenta s) => switch (s) {
  SituacaoFerramenta.disponivel => estoqueOk,
  SituacaoFerramenta.emUso => estoqueOuro,
  SituacaoFerramenta.manutencao => estoqueAlerta,
  SituacaoFerramenta.baixada => panelSlateDim,
};

Color corTipoMovFerramenta(TipoMovFerramenta t) => switch (t) {
  TipoMovFerramenta.cadastro => panelSlate,
  TipoMovFerramenta.entrega => estoqueOuro,
  TipoMovFerramenta.devolucao => estoqueOk,
  TipoMovFerramenta.manutencao => estoqueAlerta,
  TipoMovFerramenta.baixa => estoqueFalta,
};

/// "Carlos Souza · Montador".
String? _quemCom(Ferramenta f) =>
    f.comQuem == null ? null : [f.comQuem, ?f.comQuemFuncao].join(' · ');

enum _Visao { ferramentas, relatorio }

enum _Periodo {
  mes('30 dias', 30),
  trimestre('90 dias', 90),
  ano('12 meses', 365),
  tudo('Tudo', 0);

  const _Periodo(this.rotulo, this.dias);
  final String rotulo;
  final int dias;
}

/// Ferramentas do galpão: cadastro, com quem está, entregas e devoluções.
/// O "Relatório" é o histórico (para quem foi entregue, quando, quem
/// devolveu), com exportação para planilha.
class FerramentasTela extends StatefulWidget {
  const FerramentasTela({super.key});
  @override
  State<FerramentasTela> createState() => _FerramentasTelaState();
}

class _FerramentasTelaState extends State<FerramentasTela> {
  _Visao _visao = _Visao.ferramentas;
  SituacaoFerramenta? _situacao;
  _Periodo _periodo = _Periodo.trimestre;
  String _q = '';

  bool _passa(Ferramenta f) {
    if (_situacao == null && !f.ativa) return false;
    if (_situacao != null && f.situacao != _situacao) return false;
    if (_q.isEmpty) return true;
    final t = normalizar([f.nome, ?f.codigo, ?f.marca, ?f.local, ?f.comQuem, ?f.comQuemFuncao, ?f.obra].join(' '));
    return _q.split(' ').every(t.contains);
  }

  bool _passaMov(MovFerramenta m) {
    if (_q.isEmpty) return true;
    final t = normalizar([
      m.ferramentaNome, ?m.ferramentaCodigo, m.tipo.rotulo, ?m.pessoaNome, ?m.pessoaFuncao, ?m.obra, ?m.observacao, m.responsavelNome,
    ].join(' '));
    return _q.split(' ').every(t.contains);
  }

  DateTime? get _desde {
    if (_periodo.dias == 0) return null;
    final h = DateTime.now();
    return DateTime(h.year, h.month, h.day).subtract(Duration(days: _periodo.dias));
  }

  Future<void> _exportar(List<MovFerramenta> movs) async {
    final linhas = <List<Object?>>[
      ['Data', 'Ferramenta', 'Código', 'O que', 'Pessoa', 'Função', 'Obra / cliente', 'Observação', 'Registrou', 'Onde'],
      for (final m in movs)
        [
          fmtCompleta(m.criadoEm),
          m.ferramentaNome,
          m.ferramentaCodigo ?? '',
          m.tipo.rotulo,
          m.pessoaNome ?? '',
          m.pessoaFuncao ?? '',
          m.obra ?? '',
          m.observacao ?? '',
          m.responsavelNome,
          m.registradoNo == 'Gerenciador' ? 'Celular' : 'Cérebro',
        ],
    ];
    // `;` e BOM: o Excel brasileiro abre certo.
    final csv = '﻿${const CsvEncoder(fieldDelimiter: ';').convert(linhas)}';
    final caminho = await FilePicker.saveFile(
      dialogTitle: 'Exportar relatório de ferramentas',
      fileName: 'ferramentas_${DateTime.now().toIso8601String().substring(0, 10)}.csv',
      type: FileType.custom,
      allowedExtensions: const ['csv'],
    );
    if (caminho == null) return;
    final destino = caminho.toLowerCase().endsWith('.csv') ? caminho : '$caminho.csv';
    await File(destino).writeAsBytes(utf8.encode(csv));
    if (mounted) avisar(context, 'Relatório salvo');
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Ferramenta>>(
      stream: Consultas.instancia.ferramentas(incluirBaixadas: true),
      builder: (context, snapF) {
        if (snapF.hasError) return ErroConsulta(snapF.error!);
        final todas = snapF.data ?? const <Ferramenta>[];
        final ativas = todas.where((f) => f.ativa).toList();
        final comAlguem = ativas.where((f) => f.situacao == SituacaoFerramenta.emUso).length;
        final manutencao = ativas.where((f) => f.situacao == SituacaoFerramenta.manutencao).length;
        return StreamBuilder<List<MovFerramenta>>(
          key: ValueKey(_periodo),
          stream: Consultas.instancia.movimentosFerramentas(desde: _desde),
          builder: (context, snapM) {
            final movs = (snapM.data ?? const <MovFerramenta>[]).where(_passaMov).toList();
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(34, 26, 34, 34),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Cascata(
                    indice: 0,
                    child: CabecalhoPagina(
                      titulo: 'Ferramentas',
                      subtitulo: '${ativas.length} ferramentas · $comAlguem com alguém'
                          '${manutencao > 0 ? ' · $manutencao em manutenção' : ''}',
                      acoes: [
                        if (_visao == _Visao.relatorio)
                          BotaoEstoque(
                            rotulo: 'Exportar CSV',
                            icone: Icons.download_outlined,
                            onPressed: movs.isEmpty ? null : () => _exportar(movs),
                          ),
                        BotaoEstoque(
                          rotulo: 'Nova ferramenta',
                          icone: Icons.add,
                          variante: VarianteBotao.principal,
                          onPressed: () => editarFerramenta(context),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Cascata(
                    indice: 1,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ChipFiltro(rotulo: 'Ferramentas', ativo: _visao == _Visao.ferramentas, onTap: () => setState(() => _visao = _Visao.ferramentas)),
                        ChipFiltro(rotulo: 'Relatório', ativo: _visao == _Visao.relatorio, onTap: () => setState(() => _visao = _Visao.relatorio)),
                        const SizedBox(width: 12),
                        if (_visao == _Visao.ferramentas) ...[
                          ChipFiltro(rotulo: 'Todas', ativo: _situacao == null, onTap: () => setState(() => _situacao = null)),
                          for (final s in SituacaoFerramenta.values)
                            ChipFiltro(rotulo: s.rotulo, ativo: _situacao == s, onTap: () => setState(() => _situacao = s)),
                        ] else
                          for (final p in _Periodo.values)
                            ChipFiltro(rotulo: p.rotulo, ativo: _periodo == p, onTap: () => setState(() => _periodo = p)),
                        BuscaEstoque(
                          dica: _visao == _Visao.ferramentas ? 'Ferramenta, código ou pessoa' : 'Ferramenta, pessoa ou obra',
                          largura: 280,
                          onChanged: (v) => setState(() => _q = normalizar(v)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Cascata(
                    indice: 2,
                    child: _visao == _Visao.ferramentas
                        ? (snapF.hasData ? _TabelaFerramentas(lista: todas.where(_passa).toList()) : const Carregando())
                        : (snapM.hasError
                              ? ErroConsulta(snapM.error!)
                              : snapM.hasData
                              ? _TabelaRelatorio(movs: movs)
                              : const Carregando()),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

// ================================================================ tabelas

class _Tabela extends StatelessWidget {
  final List<String> colunas;
  final List<int> flex;
  final String vazio;
  final List<Widget> linhas;
  const _Tabela({required this.colunas, required this.flex, required this.vazio, required this.linhas});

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
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: Row(
              children: [
                for (final (i, t) in colunas.indexed) Expanded(flex: flex[i], child: RotuloCaixaAlta(t, cor: panelSlateDim)),
              ],
            ),
          ),
          if (linhas.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(vazio, style: TextStyle(color: panelSlate)),
            ),
          for (final (i, l) in linhas.indexed) Cascata(indice: i, child: l),
        ],
      ),
    );
  }
}

class _TabelaFerramentas extends StatelessWidget {
  final List<Ferramenta> lista;
  const _TabelaFerramentas({required this.lista});
  static const _flex = [24, 11, 22, 13, 20];

  @override
  Widget build(BuildContext context) => _Tabela(
    colunas: const ['Ferramenta', 'Situação', 'Com quem / desde', 'Local', ''],
    flex: _flex,
    vazio: 'Nenhuma ferramenta aqui. Cadastre em "Nova ferramenta" (ou pelo celular).',
    linhas: [for (final f in lista.take(500)) _LinhaFerramenta(key: ValueKey(f.id), f: f)],
  );
}

class _LinhaFerramenta extends StatelessWidget {
  final Ferramenta f;
  const _LinhaFerramenta({super.key, required this.f});

  @override
  Widget build(BuildContext context) {
    final flex = _TabelaFerramentas._flex;
    final emUso = f.situacao == SituacaoFerramenta.emUso;
    final fora = emUso || f.situacao == SituacaoFerramenta.manutencao;
    final quem = _quemCom(f);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => abrirFerramenta(context, f.id),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: hairlineNavy))),
          child: Row(
            children: [
              Expanded(
                flex: flex[0],
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(f.nome, overflow: TextOverflow.ellipsis, style: TextStyle(color: panelIvory, fontWeight: FontWeight.w600, fontSize: 13.5)),
                    if (f.codigo != null || f.marca != null)
                      Text(
                        [if (f.codigo != null) '#${f.codigo}', ?f.marca].join(' · '),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: panelSlateDim, fontSize: 12),
                      ),
                  ],
                ),
              ),
              Expanded(
                flex: flex[1],
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: PilulaStatus(rotulo: f.situacao.rotulo, cor: corSituacaoFerramenta(f.situacao), pequena: true),
                ),
              ),
              Expanded(
                flex: flex[2],
                child: fora
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            emUso ? (quem ?? 'Sem nome') : 'Manutenção',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: emUso && quem != null ? panelIvory : panelSlate, fontSize: 13),
                          ),
                          Text(
                            ['desde ${fmtQuando(f.desde, comHora: false)}', ?f.obra].join(' · '),
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: panelSlateDim, fontSize: 12),
                          ),
                        ],
                      )
                    : Text('—', style: TextStyle(color: panelSlateDim)),
              ),
              Expanded(flex: flex[3], child: Text(f.local ?? '—', overflow: TextOverflow.ellipsis, style: TextStyle(color: panelSlate, fontSize: 13))),
              Expanded(
                flex: flex[4],
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (f.situacao == SituacaoFerramenta.disponivel)
                      BotaoEstoque(rotulo: 'Entregar', icone: Icons.outbox_outlined, pequeno: true, onPressed: () => entregarFerramenta(context, f))
                    else if (fora)
                      BotaoEstoque(rotulo: 'Devolver', icone: Icons.move_to_inbox_outlined, pequeno: true, onPressed: () => devolverFerramenta(context, f))
                    else
                      BotaoEstoque(rotulo: 'Reativar', pequeno: true, variante: VarianteBotao.fantasma, onPressed: () => _reativar(context, f)),
                    const SizedBox(width: 4),
                    _MenuFerramenta(f: f),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _reativar(BuildContext context, Ferramenta f) async {
  try {
    await FerramentaService.instancia.reativar(f.id);
    if (context.mounted) avisar(context, '${f.nome} voltou ao galpão');
  } catch (e) {
    if (context.mounted) avisar(context, 'Não salvou: $e', erro: true);
  }
}

class _MenuFerramenta extends StatelessWidget {
  final Ferramenta f;
  const _MenuFerramenta({required this.f});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Mais',
      color: inkSurface2,
      icon: Icon(Icons.more_vert, size: 18, color: panelSlate),
      onSelected: (v) async {
        switch (v) {
          case 'historico':
            await abrirFerramenta(context, f.id);
          case 'editar':
            await editarFerramenta(context, f: f);
          case 'manutencao':
            final obs = await _pedirTexto(context, 'Mandar para manutenção', 'O que precisa? (opcional)');
            if (obs == null || !context.mounted) return;
            await _executar(context, () => FerramentaService.instancia.mandarParaManutencao(f.id, observacao: obs), 'Em manutenção');
          case 'baixar':
            final motivo = await _pedirTexto(context, 'Dar baixa em ${f.nome}', 'Motivo: perdida, quebrou, vendida… (opcional)');
            if (motivo == null || !context.mounted) return;
            await _executar(context, () => FerramentaService.instancia.baixar(f.id, motivo: motivo), 'Baixa registrada');
        }
      },
      itemBuilder: (_) => [
        _item('historico', Icons.history, 'Ver histórico'),
        _item('editar', Icons.edit_outlined, 'Editar dados'),
        if (f.situacao != SituacaoFerramenta.manutencao && f.ativa) _item('manutencao', Icons.build_outlined, 'Mandar para manutenção'),
        if (f.ativa) _item('baixar', Icons.delete_outline, 'Dar baixa'),
      ],
    );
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
}

Future<void> _executar(BuildContext context, Future<void> Function() acao, String ok) async {
  try {
    await acao();
    if (context.mounted) avisar(context, ok);
  } catch (e) {
    if (context.mounted) avisar(context, 'Não salvou: $e', erro: true);
  }
}

class _TabelaRelatorio extends StatelessWidget {
  final List<MovFerramenta> movs;
  const _TabelaRelatorio({required this.movs});
  static const _flex = [11, 20, 10, 20, 13, 16, 10];

  @override
  Widget build(BuildContext context) => _Tabela(
    colunas: const ['Data', 'Ferramenta', 'O que', 'Pessoa', 'Obra / cliente', 'Observação', 'Registrou'],
    flex: _flex,
    vazio: 'Nada no período. Cada entrega e devolução feita aqui ou no celular aparece aqui.',
    linhas: [
      for (final m in movs.take(500))
        Material(
          key: ValueKey(m.id),
          color: Colors.transparent,
          child: InkWell(
            onTap: () => abrirFerramenta(context, m.ferramentaId),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: hairlineNavy))),
              child: Row(
                children: [
                  Expanded(flex: _flex[0], child: Text(fmtDiaHora(m.criadoEm), style: TextStyle(color: panelSlateDim, fontSize: 12.5))),
                  Expanded(
                    flex: _flex[1],
                    child: Text(
                      [m.ferramentaNome, if (m.ferramentaCodigo != null) '#${m.ferramentaCodigo}'].join(' · '),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: panelIvory, fontWeight: FontWeight.w600, fontSize: 13.5),
                    ),
                  ),
                  Expanded(
                    flex: _flex[2],
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: PilulaStatus(rotulo: m.tipo.rotulo, cor: corTipoMovFerramenta(m.tipo), pequena: true),
                    ),
                  ),
                  Expanded(
                    flex: _flex[3],
                    child: Text(
                      m.pessoaNome == null ? '—' : [m.pessoaNome, ?m.pessoaFuncao].join(' · '),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: m.pessoaNome == null ? panelSlateDim : panelIvory, fontSize: 13),
                    ),
                  ),
                  Expanded(flex: _flex[4], child: Text(m.obra ?? '—', overflow: TextOverflow.ellipsis, style: TextStyle(color: panelSlate, fontSize: 13))),
                  Expanded(
                    flex: _flex[5],
                    child: Text(m.observacao ?? '', overflow: TextOverflow.ellipsis, maxLines: 2, style: TextStyle(color: panelSlate, fontSize: 12.5)),
                  ),
                  Expanded(
                    flex: _flex[6],
                    child: Text(
                      [m.responsavelNome.split(' ').first, if (m.registradoNo == 'Gerenciador') 'celular'].join(' · '),
                      style: TextStyle(color: panelSlate, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
    ],
  );
}

// ================================================================ diálogos

/// Texto livre opcional ("" = ok sem texto; null = cancelou).
Future<String?> _pedirTexto(BuildContext context, String titulo, String rotulo) {
  final ctrl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => molduraDialogo(
      titulo: titulo,
      acoes: [
        BotaoEstoque(rotulo: 'Cancelar', variante: VarianteBotao.fantasma, onPressed: () => Navigator.pop(ctx)),
        BotaoEstoque(rotulo: 'Confirmar', variante: VarianteBotao.principal, icone: Icons.check, onPressed: () => Navigator.pop(ctx, ctrl.text.trim())),
      ],
      child: TextField(
        controller: ctrl,
        autofocus: true,
        style: textoDialogo,
        decoration: campoDialogo(rotulo),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
    ),
  ).whenComplete(ctrl.dispose);
}

/// Cria ([f] nulo) ou edita os dados de cadastro.
Future<void> editarFerramenta(BuildContext context, {Ferramenta? f}) =>
    showDialog(context: context, builder: (_) => _EditarFerramenta(f));

class _EditarFerramenta extends StatefulWidget {
  final Ferramenta? f;
  const _EditarFerramenta(this.f);
  @override
  State<_EditarFerramenta> createState() => _EditarFerramentaState();
}

class _EditarFerramentaState extends State<_EditarFerramenta> {
  late final _nome = TextEditingController(text: widget.f?.nome ?? '');
  late final _codigo = TextEditingController(text: widget.f?.codigo ?? '');
  late final _marca = TextEditingController(text: widget.f?.marca ?? '');
  late final _local = TextEditingController(text: widget.f?.local ?? '');
  late final _obs = TextEditingController(text: widget.f?.observacao ?? '');
  bool _salvando = false;

  @override
  void dispose() {
    for (final c in [_nome, _codigo, _marca, _local, _obs]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _salvar() async {
    if (_nome.text.trim().isEmpty) {
      avisar(context, 'Escreva o nome da ferramenta', erro: true);
      return;
    }
    setState(() => _salvando = true);
    final dados = Ferramenta(
      id: widget.f?.id ?? '',
      nome: _nome.text,
      codigo: _codigo.text,
      marca: _marca.text,
      local: _local.text,
      observacao: _obs.text,
    );
    try {
      if (widget.f == null) {
        await FerramentaService.instancia.criar(dados);
      } else {
        await FerramentaService.instancia.atualizar(dados);
      }
      if (!mounted) return;
      avisar(context, widget.f == null ? 'Ferramenta cadastrada' : 'Dados salvos');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) avisar(context, 'Não salvou: $e', erro: true);
      setState(() => _salvando = false);
    }
  }

  Widget _linha(List<Widget> filhos) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        for (final (i, f) in filhos.indexed) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(child: f),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final novo = widget.f == null;
    return molduraDialogo(
      titulo: novo ? 'Nova ferramenta' : 'Editar ferramenta',
      subtitulo: novo ? 'Nasce no galpão. Só o nome é obrigatório.' : null,
      largura: 560,
      acoes: [
        BotaoEstoque(rotulo: 'Cancelar', variante: VarianteBotao.fantasma, onPressed: () => Navigator.pop(context)),
        BotaoEstoque(rotulo: 'Salvar', variante: VarianteBotao.principal, icone: Icons.check, carregando: _salvando, onPressed: _salvar),
      ],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _linha([TextField(controller: _nome, autofocus: novo, style: textoDialogo, decoration: campoDialogo('Nome (ex.: Furadeira de impacto)'))]),
            _linha([
              TextField(controller: _codigo, style: textoDialogo, decoration: campoDialogo('Código / patrimônio')),
              TextField(controller: _marca, style: textoDialogo, decoration: campoDialogo('Marca / modelo')),
            ]),
            _linha([TextField(controller: _local, style: textoDialogo, decoration: campoDialogo('Onde fica guardada'))]),
            _linha([TextField(controller: _obs, style: textoDialogo, maxLines: 2, decoration: campoDialogo('Observação'))]),
          ],
        ),
      ),
    );
  }
}

/// Saída do galpão. Tudo opcional: pessoa, função, obra, observação.
Future<void> entregarFerramenta(BuildContext context, Ferramenta f) =>
    showDialog(context: context, builder: (_) => _EntregarFerramenta(f));

class _EntregarFerramenta extends StatefulWidget {
  final Ferramenta f;
  const _EntregarFerramenta(this.f);
  @override
  State<_EntregarFerramenta> createState() => _EntregarFerramentaState();
}

class _EntregarFerramentaState extends State<_EntregarFerramenta> {
  final _funcao = TextEditingController();
  final _obra = TextEditingController();
  final _obs = TextEditingController();
  TextEditingController? _pessoa;
  bool _salvando = false;

  @override
  void dispose() {
    for (final c in [_funcao, _obra, _obs]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _salvar() async {
    setState(() => _salvando = true);
    try {
      await FerramentaService.instancia.entregar(
        widget.f.id,
        pessoaNome: _pessoa?.text,
        pessoaFuncao: _funcao.text,
        obra: _obra.text,
        observacao: _obs.text,
      );
      if (!mounted) return;
      final quem = _pessoa?.text.trim() ?? '';
      avisar(context, quem.isEmpty ? '${widget.f.nome} saiu do galpão' : '${widget.f.nome} entregue a $quem');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) avisar(context, 'Não salvou: $e', erro: true);
      setState(() => _salvando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return molduraDialogo(
      titulo: 'Entregar ferramenta',
      subtitulo: '${widget.f.nomeCompleto}. Nada aqui é obrigatório, mas o nome ajuda a saber com quem está.',
      largura: 560,
      acoes: [
        BotaoEstoque(rotulo: 'Cancelar', variante: VarianteBotao.fantasma, onPressed: () => Navigator.pop(context)),
        BotaoEstoque(rotulo: 'Entregar', variante: VarianteBotao.principal, icone: Icons.outbox_outlined, carregando: _salvando, onPressed: _salvar),
      ],
      child: StreamBuilder<List<MovFerramenta>>(
        stream: Consultas.instancia.movimentosFerramentas(limite: 300),
        builder: (context, snap) {
          // Quem já pegou ferramenta antes, para sugerir.
          final pessoas = <String, String?>{};
          for (final m in snap.data ?? const <MovFerramenta>[]) {
            if (m.pessoaNome != null) pessoas.putIfAbsent(m.pessoaNome!, () => m.pessoaFuncao);
          }
          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Autocomplete<String>(
                  optionsBuilder: (v) {
                    final q = normalizar(v.text);
                    if (q.isEmpty) return const [];
                    return pessoas.keys.where((p) => normalizar(p).contains(q)).take(6);
                  },
                  onSelected: (p) {
                    if (_funcao.text.isEmpty && pessoas[p] != null) _funcao.text = pessoas[p]!;
                  },
                  fieldViewBuilder: (context, ctrl, foco, aoEnviar) {
                    _pessoa = ctrl;
                    return TextField(
                      controller: ctrl,
                      focusNode: foco,
                      autofocus: true,
                      style: textoDialogo,
                      textCapitalization: TextCapitalization.words,
                      decoration: campoDialogo('Para quem (opcional)'),
                      onSubmitted: (_) => aoEnviar(),
                    );
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _funcao, style: textoDialogo, decoration: campoDialogo('Função (opcional)'))),
                    const SizedBox(width: 10),
                    Expanded(child: TextField(controller: _obra, style: textoDialogo, decoration: campoDialogo('Obra / cliente (opcional)'))),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(controller: _obs, style: textoDialogo, decoration: campoDialogo('Observação (opcional)')),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Volta ao galpão (de uso ou de manutenção).
Future<void> devolverFerramenta(BuildContext context, Ferramenta f) async {
  final quem = _quemCom(f);
  final obs = await _pedirTexto(
    context,
    quem == null ? 'Devolver ${f.nome}' : 'Devolver ${f.nome} (com $quem)',
    'Como voltou? (opcional)',
  );
  if (obs == null || !context.mounted) return;
  await _executar(context, () => FerramentaService.instancia.devolver(f.id, observacao: obs), '${f.nome} voltou ao galpão');
}

/// Ficha da ferramenta: situação, dados e o histórico completo.
Future<void> abrirFerramenta(BuildContext context, String id) =>
    showDialog(context: context, builder: (_) => _FichaFerramenta(id));

class _FichaFerramenta extends StatelessWidget {
  final String id;
  const _FichaFerramenta(this.id);

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Ferramenta?>(
      stream: Consultas.instancia.ferramenta(id),
      builder: (context, snap) {
        final f = snap.data;
        if (f == null) {
          return molduraDialogo(titulo: 'Ferramenta', child: snap.hasData ? Text('Não encontrada.', style: textoDialogo) : const Carregando());
        }
        final emUso = f.situacao == SituacaoFerramenta.emUso;
        final fora = emUso || f.situacao == SituacaoFerramenta.manutencao;
        final quem = _quemCom(f);
        return molduraDialogo(
          titulo: f.nome,
          subtitulo: [if (f.codigo != null) '#${f.codigo}', ?f.marca, if (f.local != null) 'guardada em ${f.local}'].join(' · '),
          largura: 620,
          acoes: [
            BotaoEstoque(rotulo: 'Editar', variante: VarianteBotao.fantasma, onPressed: () => editarFerramenta(context, f: f)),
            if (f.situacao == SituacaoFerramenta.disponivel)
              BotaoEstoque(rotulo: 'Entregar', icone: Icons.outbox_outlined, variante: VarianteBotao.principal, onPressed: () => entregarFerramenta(context, f))
            else if (fora)
              BotaoEstoque(rotulo: 'Devolver', icone: Icons.move_to_inbox_outlined, variante: VarianteBotao.principal, onPressed: () => devolverFerramenta(context, f)),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  PilulaStatus(rotulo: f.situacao.rotulo, cor: corSituacaoFerramenta(f.situacao)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      [
                        if (emUso) quem ?? 'sem nome',
                        ?f.obra,
                        'desde ${fmtQuando(f.desde)}',
                      ].join(' · '),
                      style: TextStyle(color: panelIvory, fontSize: 13.5),
                    ),
                  ),
                ],
              ),
              if (f.observacao != null) ...[
                const SizedBox(height: 8),
                Text(f.observacao!, style: TextStyle(color: panelSlate, fontSize: 13)),
              ],
              const SizedBox(height: 18),
              RotuloCaixaAlta('Histórico', cor: panelSlateDim),
              const SizedBox(height: 8),
              Flexible(
                child: StreamBuilder<List<MovFerramenta>>(
                  stream: Consultas.instancia.movimentosDaFerramenta(id),
                  builder: (context, s) {
                    final movs = s.data ?? const <MovFerramenta>[];
                    if (!s.hasData) return const Carregando();
                    return ListView.builder(
                      shrinkWrap: true,
                      itemCount: movs.length,
                      itemBuilder: (context, i) {
                        final m = movs[i];
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                margin: const EdgeInsets.only(top: 5),
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(color: corTipoMovFerramenta(m.tipo), shape: BoxShape.circle),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      [m.descricao, ?m.obra].join(' · '),
                                      style: TextStyle(color: panelIvory, fontSize: 13.5, fontWeight: FontWeight.w600),
                                    ),
                                    Text(
                                      [
                                        fmtDiaHora(m.criadoEm),
                                        'por ${m.responsavelNome.split(' ').first}${m.registradoNo == 'Gerenciador' ? ' (celular)' : ''}',
                                        ?m.observacao,
                                      ].join(' · '),
                                      style: TextStyle(color: panelSlateDim, fontSize: 12),
                                    ),
                                  ],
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
      },
    );
  }
}
