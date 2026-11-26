/// Corpo da função JS dos portais, executado com `callAsyncJavaScript`.
/// Recebe um único argumento `a` (dicionário) e devolve `{ok, out}` ou `{ok:false, code, msg}`.
/// Nada do agente é interpolado aqui: tudo chega por `a`.
enum PortalJS {
    static let body = #"""
const SEL = 'a[href],button,input:not([type=hidden]),select,textarea,[role=button],[contenteditable]:not([contenteditable=false]),[onclick]';
const ok = out => ({ ok: true, out: String(out) });
const fail = (code, msg) => ({ ok: false, code, msg });
const clean = (s, n) => { s = String(s == null ? '' : s).replace(/\s+/g, ' ').trim(); return s.length > n ? s.slice(0, n - 1) + '…' : s; };
const q = s => JSON.stringify(s);
const MASK = '••••';
const isPw = el => el && el.tagName === 'INPUT' && (el.type || '').toLowerCase() === 'password';
const byRef = r => r ? document.querySelector('[data-peep-ref="' + CSS.escape(r) + '"]') : null;
const missing = r => fail('notFound', '@' + r + ' não existe mais (a página mudou?): rode snapshot de novo');
const sleep = ms => new Promise(res => setTimeout(res, ms));

function visible(el) {
  if (!el || !el.isConnected) return false;
  const rs = el.getClientRects();
  if (![].some.call(rs, r => r.width > 0 || r.height > 0)) return false;
  const cs = getComputedStyle(el);
  return cs.visibility !== 'hidden' && cs.display !== 'none';
}

function label(el) {
  let t = el.getAttribute('aria-label') || '';
  const lb = el.getAttribute('aria-labelledby');
  if (!t && lb) t = lb.split(/\s+/).map(id => (document.getElementById(id) || {}).innerText || '').join(' ');
  if (!t && el.labels && el.labels.length) t = el.labels[0].innerText;
  if (!t && !/^(INPUT|SELECT|TEXTAREA)$/.test(el.tagName)) t = el.innerText || el.textContent;
  if (!t) t = el.getAttribute('title') || el.getAttribute('alt') || ((el.querySelector && el.querySelector('img[alt]')) || {}).alt || '';
  return clean(t, 80);
}

function shownValue(el) {
  if (isPw(el)) return el.value ? MASK : '';
  if (el.tagName === 'SELECT') { const o = el.options[el.selectedIndex]; return o ? o.text : ''; }
  return el.value;
}

function describe(el) {
  const tag = el.tagName.toLowerCase(), role = el.getAttribute('role');
  const attr = (n, v) => v ? ' ' + n + '=' + q(clean(v, 40)) : '';
  let head, tail = label(el);
  if (tag === 'a') {
    head = 'link';
    const href = el.getAttribute('href') || '';
    if (href && !href.startsWith('javascript:')) tail += ' → ' + clean(href, 60);
  } else if (tag === 'input') {
    const ty = (el.type || 'text').toLowerCase();
    if (/^(button|submit|reset|image)$/.test(ty)) { head = 'button type=' + ty; tail = tail || clean(el.value, 80); }
    else if (ty === 'checkbox' || ty === 'radio') { head = 'input type=' + ty + attr('name', el.name); tail += ' marcado=' + el.checked; }
    else if (ty === 'file') head = 'input type=file' + attr('name', el.name);
    else { head = 'input type=' + ty + attr('name', el.name) + attr('placeholder', el.placeholder); tail += ' valor=' + q(clean(shownValue(el), 100)); }
  } else if (tag === 'textarea') {
    head = 'textarea' + attr('name', el.name) + attr('placeholder', el.placeholder);
    tail += ' valor=' + q(clean(el.value, 100));
  } else if (tag === 'select') {
    head = 'select' + attr('name', el.name);
    const opts = [].slice.call(el.options, 0, 15).map(o => clean(o.text, 30));
    tail += ' valor=' + q(shownValue(el)) + ' opções: ' + opts.join(' | ') + (el.options.length > 15 ? ' | …' : '');
  } else if (tag === 'button' || role === 'button') {
    head = 'button';
  } else if (el.isContentEditable) {
    head = 'editável'; tail = clean(el.innerText, 80);
  } else {
    head = tag + ' clicável';
  }
  if (el.disabled || el.getAttribute('aria-disabled') === 'true') tail += ' (desabilitado)';
  return '[' + head + '] ' + tail.trim();
}

function editable(el) {
  if (!el || el.disabled || el.readOnly) return false;
  if (el.isContentEditable || el.tagName === 'TEXTAREA') return true;
  return el.tagName === 'INPUT' && !/^(checkbox|radio|button|submit|reset|file|image|range|color|hidden)$/.test((el.type || '').toLowerCase());
}

// Setter nativo do protótipo: o React/Vue sobrescrevem `value` na instância e não veriam a mudança.
function setValue(el, v) {
  const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype
    : el.tagName === 'SELECT' ? HTMLSelectElement.prototype : HTMLInputElement.prototype;
  Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, v);
}
const fireInput = (el, type, data) => el.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: type, data }));
const fireChange = el => el.dispatchEvent(new Event('change', { bubbles: true }));

function caret(el) { try { return [el.selectionStart, el.selectionEnd]; } catch (_) { return [null, null]; } }
function setCaret(el, p) { try { el.setSelectionRange(p, p); } catch (_) {} }

function insertText(el, text) {
  el.focus();
  if (el.isContentEditable) {
    if (!document.execCommand('insertText', false, text)) { el.textContent += text; fireInput(el, 'insertText', text); }
    return;
  }
  const v = el.value, [s, e] = caret(el);
  el.dispatchEvent(new InputEvent('beforeinput', { bubbles: true, cancelable: true, inputType: 'insertText', data: text }));
  setValue(el, s == null ? v + text : v.slice(0, s) + text + v.slice(e));
  if (s != null) setCaret(el, s + text.length);
  fireInput(el, 'insertText', text);
}

function backspace(el) {
  if (el.isContentEditable) { document.execCommand('delete'); return; }
  const v = el.value; let [s, e] = caret(el);
  if (s == null) { s = v.length; e = s; }
  if (s === e && s > 0) s -= 1;
  setValue(el, v.slice(0, s) + v.slice(e)); setCaret(el, s);
  fireInput(el, 'deleteContentBackward', null);
}

const KEYS = { Enter: 13, Tab: 9, Escape: 27, ArrowUp: 38, ArrowDown: 40, ArrowLeft: 37, ArrowRight: 39, Backspace: 8 };

function keyEvent(el, type, key) {
  const kc = KEYS[key];
  const ev = new KeyboardEvent(type, { key, code: key, bubbles: true, cancelable: true, composed: true });
  // keyCode/which não entram pelo construtor; páginas antigas ainda leem esses campos.
  Object.defineProperty(ev, 'keyCode', { get: () => kc });
  Object.defineProperty(ev, 'which', { get: () => kc });
  return el.dispatchEvent(ev);
}

function nextFocusable(from) {
  const all = [].filter.call(document.querySelectorAll('a[href],button,input,select,textarea,[tabindex],[contenteditable]'),
    e => e.tabIndex >= 0 && !e.disabled && (e.type || '') !== 'hidden' && visible(e));
  const i = all.indexOf(from);
  return all[(i + 1) % all.length];
}

function maskedClone(el) {
  const c = el.cloneNode(true);
  const pws = [].slice.call(c.querySelectorAll ? c.querySelectorAll('input[type=password i]') : []);
  if (c.matches && c.matches('input[type=password i]')) pws.push(c);
  pws.forEach(p => { if (p.hasAttribute('value')) p.setAttribute('value', MASK); });
  return c;
}

const target = () => { if (!a.ref) return null; return byRef(a.ref); };

switch (a.op) {
case 'snapshot': {
  document.querySelectorAll('[data-peep-ref]').forEach(e => e.removeAttribute('data-peep-ref'));
  const els = [].filter.call(document.querySelectorAll(SEL), visible);
  const lines = [];
  els.slice(0, 300).forEach((el, i) => { el.setAttribute('data-peep-ref', 'e' + (i + 1)); lines.push('@e' + (i + 1) + ' ' + describe(el)); });
  if (els.length > 300) lines.push('… mais ' + (els.length - 300) + ' elementos (teto de 300; role a página e rode snapshot de novo)');
  return ok(lines.length ? lines.join('\n') : '(nenhum elemento interativo visível)');
}
case 'click': {
  const el = target(); if (!el) return missing(a.ref);
  const d = describe(el);
  el.scrollIntoView({ block: 'center', inline: 'center' });
  if (el.focus) el.focus();
  el.click();
  return ok('clicado @' + a.ref + ' ' + d);
}
case 'fill': {
  const el = target(); if (!el) return missing(a.ref);
  const v = String(a.value);
  el.scrollIntoView({ block: 'center' });
  if (el.tagName === 'INPUT' && /^(checkbox|radio)$/.test(el.type)) {
    const want = /^(true|1|sim|on|yes)$/i.test(v.trim());
    if (!/^(true|false|1|0|sim|não|nao|on|off|yes|no)$/i.test(v.trim())) return fail('badRequest', 'checkbox/radio aceita "true" ou "false"');
    if (el.checked !== want) el.click();   // click() dispara click/input/change, como o usuário
    return ok('@' + a.ref + ' marcado=' + el.checked);
  }
  if (el.tagName === 'SELECT') {
    const opts = [].slice.call(el.options), t = v.trim().toLowerCase();
    const o = opts.find(o => o.value === v) || opts.find(o => o.text.trim().toLowerCase() === t) || opts.find(o => o.text.toLowerCase().includes(t));
    if (!o) return fail('notFound', 'opção ' + q(v) + ' não existe. Opções: ' + opts.map(o => o.text.trim()).join(' | '));
    el.focus(); setValue(el, o.value); fireInput(el, 'insertReplacementText', null); fireChange(el);
    return ok('@' + a.ref + ' selecionado ' + q(o.text.trim()));
  }
  if (el.isContentEditable) {
    el.focus(); document.execCommand('selectAll', false, null);
    if (!document.execCommand('insertText', false, v)) { el.textContent = v; fireInput(el, 'insertText', v); }
    return ok('@' + a.ref + ' preenchido');
  }
  if (!editable(el)) return fail('badRequest', '@' + a.ref + ' não é um campo editável: ' + describe(el));
  el.focus(); setValue(el, v); fireInput(el, 'insertText', v); fireChange(el);
  return ok('@' + a.ref + ' preenchido' + (isPw(el) ? ' (senha)' : ' valor=' + q(clean(el.value, 100))));
}
case 'type': {
  let el = document.activeElement;
  if (!editable(el)) el = byRef(a.last);
  if (!editable(el)) return fail('notFound', 'nenhum campo focado: use click @eN ou fill @eN antes');
  insertText(el, String(a.value));
  return ok('digitado em ' + describe(el));
}
case 'key': {
  const key = a.key, act = document.activeElement;
  const el = (act && act !== document.body) ? act : (byRef(a.last) || document.body);
  const go = keyEvent(el, 'keydown', key);
  let note = '';
  if (go) {
    const tag = el.tagName;
    if (key === 'Enter') {
      if (tag === 'INPUT' && el.form && !/^(button|reset|checkbox|radio|file)$/.test(el.type)) {
        if (el.form.requestSubmit) el.form.requestSubmit(); else el.form.submit();
        note = ' (formulário enviado)';
      } else if (tag === 'BUTTON' || tag === 'A' || el.getAttribute('role') === 'button') { el.click(); note = ' (clicado)'; }
      else if (tag === 'TEXTAREA' || el.isContentEditable) insertText(el, '\n');
    } else if (key === 'Tab') {
      const n = nextFocusable(el); if (n) { n.focus(); note = ' (foco: ' + describe(n) + ')'; }
    } else if (key === 'Backspace' && editable(el)) backspace(el);
  }
  keyEvent(el, 'keyup', key);
  return ok(key + ' em ' + (el === document.body ? 'página' : describe(el)) + note + (go ? '' : ' (a página tratou a tecla)'));
}
case 'scroll': {
  if (a.ref) {
    const el = target(); if (!el) return missing(a.ref);
    el.scrollIntoView({ block: 'center' });
    return ok('rolado até @' + a.ref + ' ' + describe(el));
  }
  const dy = a.dy, se = document.scrollingElement || document.documentElement, before = se.scrollTop;
  window.scrollBy({ top: dy, behavior: 'instant' });
  let where = 'página';
  if (se.scrollTop === before) {
    // A página não rolou: tenta o contêiner rolável sob o centro da tela (apps com rolagem interna).
    for (let n = document.elementFromPoint(innerWidth / 2, innerHeight / 2); n && n !== document.body; n = n.parentElement) {
      if (/(auto|scroll)/.test(getComputedStyle(n).overflowY) && n.scrollHeight > n.clientHeight) {
        const b = n.scrollTop; n.scrollTop += dy;
        if (n.scrollTop !== b) { where = 'contêiner ' + n.tagName.toLowerCase(); break; }
      }
    }
    if (where === 'página') where = 'nada rolou (fim da página?)';
  }
  return ok('rolado ' + (dy > 0 ? 'para baixo ' : 'para cima ') + Math.abs(dy) + 'px: ' + where + '; posição ' +
    Math.round(se.scrollTop) + ' de ' + Math.max(0, se.scrollHeight - innerHeight));
}
case 'wait': {
  const t0 = Date.now();
  for (;;) {
    const el = byRef(a.ref);
    if (el && visible(el)) return ok('@' + a.ref + ' visível após ' + (Date.now() - t0) + ' ms: ' + describe(el));
    if (Date.now() - t0 >= a.ms) return fail('failed', '@' + a.ref + ' não apareceu em ' + a.ms + ' ms (refs só existem depois de um snapshot)');
    await sleep(100);
  }
}
case 'text': {
  const el = a.ref ? target() : (document.body || document.documentElement);
  if (!el) return missing(a.ref);
  if (/^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName)) return ok(shownValue(el));
  return ok(el.innerText != null ? el.innerText : el.textContent);   // innerText não inclui valores de campos
}
case 'html': {
  const el = a.ref ? target() : document.documentElement;
  if (!el) return missing(a.ref);
  return ok(maskedClone(el).outerHTML);
}
}
return fail('badRequest', 'ação desconhecida: ' + a.op);
"""#
}
