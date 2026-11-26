# Peep Terminal — prompts de imagem e tamanhos

Use estes prompts numa IA de imagem (GPT-Image, Midjourney, FLUX, Gemini…). Gere sempre a **arte-mestra em
1024×1024 px** (ou maior), fundo sólido, e reduza para os outros tamanhos depois. Assim tudo sai com a mesma cara.

**Paleta ADL (passe junto no prompt):**
- azul profundo `#0B1F3B`;
- dourado fosco `#C9A961`;
- terracota `#B85C4E`;
- branco quente `#FAF8F5`;
- areia `#D4C4B0`.

**Ideia da marca:** um "olho que espia" o terminal (peep = espiar). Junta um prompt de terminal (`>_`) a uma
pupila ou abertura, num selo sofisticado, minimalista e geométrico.

---

## 1. Logo principal (símbolo)

> Minimalist geometric app logo for "Peep Terminal", a premium macOS terminal for orchestrating AI agents. A single bold symbol: a stylized eye whose pupil is a terminal prompt ">_", built from clean geometric strokes. Matte gold (#C9A961) symbol on deep navy (#0B1F3B), with a thin terracotta (#B85C4E) accent line under the prompt. Flat vector style, no gradients or only a very subtle one, crisp edges, generous negative space, centered, balanced, timeless, luxury tech brand feel. No text, no mockup, no shadows outside the shape. 1:1, 1024×1024.

**Variações para pedir:**
- versão monocromática dourada em fundo transparente;
- versão em branco quente (`#FAF8F5`) para fundos escuros;
- versão em azul profundo para fundos claros.

## 2. Logo horizontal (símbolo + nome)

> Horizontal logotype: the eye-prompt symbol on the left and the wordmark "Peep Terminal" on the right in a modern geometric sans-serif (similar to Manrope, semibold), warm white (#FAF8F5) text, gold (#C9A961) symbol, on deep navy (#0B1F3B) background. Clean kerning, minimal, premium. Flat vector, no effects. Aspect ratio 4:1.

**Tamanhos:** 2000×500 px (mestre), 1200×300 px e 600×150 px. Gere também em fundo transparente (PNG/SVG).

## 3. Ícone do app macOS (Dock)

> macOS Big Sur style app icon, rounded square ("squircle") with soft depth. Deep navy (#0B1F3B) base with a very subtle top-light gradient. Centered: the gold (#C9A961) eye-shaped symbol whose pupil is a glowing terminal prompt ">_" with a terracotta (#B85C4E) cursor bar. Gentle inner shadow, refined highlights, premium and calm. Keep all important detail inside the central 80% of the canvas. No text. 1024×1024 px.

**Medidas do ícone macOS** (o `iconutil` monta o `.icns` com elas):

| Arquivo | Pixels |
|---|---|
| icon_16x16.png | 16×16 |
| icon_16x16@2x.png | 32×32 |
| icon_32x32.png | 32×32 |
| icon_32x32@2x.png | 64×64 |
| icon_128x128.png | 128×128 |
| icon_128x128@2x.png | 256×256 |
| icon_256x256.png | 256×256 |
| icon_256x256@2x.png | 512×512 |
| icon_512x512.png | 512×512 |
| icon_512x512@2x.png | 1024×1024 |

Margem: a forma arredondada ocupa cerca de **824×824 px centrados** dentro de 1024×1024 (cerca de 100 px de respiro em cada lado), que é a grade da Apple. Nos tamanhos 16 e 32, simplifique o desenho e tire o cursor terracota, senão vira borrão.

## 4. Favicon e ícones web (página de acesso remoto no celular)

> Simplified favicon version of the Peep Terminal symbol: gold (#C9A961) eye with ">_" pupil on solid deep navy (#0B1F3B), ultra-bold strokes, readable at 16 pixels, flat, no fine details, no text. 1:1.

| Uso | Tamanho | Formato |
|---|---|---|
| favicon.ico | 16×16, 32×32, 48×48 (multi-tamanho) | ICO |
| favicon.svg | vetor | SVG |
| apple-touch-icon | 180×180 | PNG, sem transparência |
| PWA "any" | 192×192 e 512×512 | PNG |
| PWA "maskable" | 512×512, conteúdo nos 80% centrais | PNG |
| Safari pinned tab | vetor de uma cor | SVG |

## 5. Ícone Android (APK / app do celular)

> Android adaptive icon foreground: the gold (#C9A961) eye-shaped symbol with a ">_" pupil and a terracotta (#B85C4E) cursor, centered, flat with subtle depth, on a fully transparent background. Keep the symbol inside the central 66% safe zone. No text. 1024×1024.

> Android adaptive icon background: solid deep navy (#0B1F3B) with a barely visible diagonal gradient to #102847. No elements. 1024×1024.

| Peça | Tamanho |
|---|---|
| Ícone adaptativo: frente + fundo | 108×108 dp, ou seja **432×432 px** (xxxhdpi), com o símbolo dentro dos 72×72 dp centrais (288 px) |
| Ícone legado (mipmap) | 48 dp: 48, 72, 96, 144 e 192 px (mdpi → xxxhdpi) |
| Ícone da Play Store | **512×512 px**, PNG 32 bits |
| Imagem de destaque (Play Store) | **1024×500 px** |
| Ícone monocromático (Android 13+) | 432×432 px, um tom só, fundo transparente |

## 6. Ícone iOS (se fizer um app de celular)

Arte-mestra de **1024×1024 px**, sem transparência e sem cantos arredondados (o iOS arredonda). Use o prompt do item 3,
trocando "macOS Big Sur style" por "iOS app icon, full-bleed square, no rounded corners".

## 7. Extras de divulgação

> Wide hero banner for a premium macOS terminal app: a dark deep-navy (#0B1F3B) workspace with several floating terminal windows connected by thin glowing gold (#C9A961) cables, an infinite dotted canvas in the background, one window highlighted with a terracotta (#B85C4E) accent, cinematic soft lighting, elegant, minimal, product-shot feel, no readable text. 16:9.

| Peça | Tamanho |
|---|---|
| Banner do site ou README | 1600×900 px (16:9) |
| Prévia de link (Open Graph) | 1200×630 px |
| Post quadrado | 1080×1080 px |
| Story / vertical | 1080×1920 px |

---

**Dica:** depois de escolher a arte-mestra do ícone, coloque-a em `scripts/` e troque o `make-icon.swift` (que hoje
desenha o ícone por código) por um passo que redimensiona o PNG nos 10 tamanhos da tabela do item 3.
