/// Endereço do Gerenciador web (celular / iPhone).
const urlGerenciador = 'https://dellalio-a1.web.app';

/// Endereço do web da produção (pedido de material).
const urlProducao = 'https://dellalio-producao.web.app';

/// Conteúdo do QR da etiqueta do material: um link. A câmera comum do
/// celular abre a ficha direto no Gerenciador; os leitores dos apps tiram o
/// id daqui.
String qrDoMaterial(String id) => '$urlGerenciador/material/$id';

/// Id do material num QR Dellalio, ou null se não for um. Aceita o link
/// atual (com ou sem `#`), o curto `/m/<id>` e as etiquetas antigas
/// (`dellalio://material/<id>`).
String? idDoQr(String? valor) {
  if (valor == null) return null;
  final m = RegExp(
    r'^(?:dellalio://material/|https?://dellalio-(?:a1|producao)\.(?:web\.app|firebaseapp\.com)/(?:#/)?(?:material|m)/)([A-Za-z0-9_-]+)/?$',
  ).firstMatch(valor.trim());
  return m?[1];
}
