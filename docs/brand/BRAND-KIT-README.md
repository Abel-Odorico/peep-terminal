# Peep Terminal · Brand Kit

Identidade visual ADL, baseada nas imagens geradas nesta conversa. Inclui masters, logotipo horizontal, 10 tamanhos macOS .iconset, favicon ICO, ícones PWA, Android, iOS e peças de divulgação.

## macOS
Em um Mac, executar `iconutil -c icns macos/PeepTerminal.iconset -o macos/PeepTerminal.icns`. O arquivo `.icns` não está incluído, pois iconutil só está disponível no macOS.

## Observações importantes
- PNGs em múltiplos tamanhos são versões redimensionadas das artes geradas, não novas gerações.
- `web/favicon.svg` e `web/safari-pinned-tab.svg` são reconstruções vetoriais aproximadas para uso técnico; **não são vetorização exata do master**.
- Para resoluções muito pequenas, foram usados traços mais grossos da arte simplificada.
- O asset macOS conserva o fundo original da geração; pode precisar de ajuste de máscara/transparência antes de publicação formal no Dock.
- PWA maskable foi entregue com borda, mas é recomendável testar clipping nos lançadores.
- A tipografia do logo horizontal vem da arte raster gerada.
- Paleta ADL: #0B1F3B, #C9A961, #B85C4E, #FAF8F5, #D4C4B0.
