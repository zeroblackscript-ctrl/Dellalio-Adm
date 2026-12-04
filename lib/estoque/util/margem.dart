import '../models/enums.dart';

/// Margem de segurança do estoque: uma parte do físico que ninguém conta
/// como disponível (lista, pedido da produção, mínimo). Fica guardada pra
/// imprevisto (chapa que quebra, peça que volta). Padrão: 5% do físico.
///
/// Configurável no Cérebro (Configurações), gravada em
/// `config/estoque.margemSeguranca` e ouvida ao vivo pelos três apps.
class MargemSeguranca {
  MargemSeguranca._();

  /// Fração do físico (0,05 = 5%).
  static double percentual = 0.05;

  /// Quanto do [fisico] fica de margem. Unidade inteira (chapa, unidade,
  /// caixa) arredonda **pra cima**: a margem nunca fica abaixo dos 5%.
  /// Ex.: 18 chapas → 1; 4 chapas → 1; 260 m → 13 m.
  static double de(double fisico, UnidadeEstoque unidade) {
    if (fisico <= 0 || percentual <= 0) return 0;
    final m = fisico * percentual;
    final arredondada = unidade.inteira ? m.ceilToDouble() : (m * 100).ceilToDouble() / 100;
    return arredondada > fisico ? fisico : arredondada;
  }

  /// "5%".
  static String get rotulo {
    final p = percentual * 100;
    return '${p == p.roundToDouble() ? p.round() : p.toStringAsFixed(1).replaceAll('.', ',')}%';
  }
}
