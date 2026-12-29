// Apply Deck form engine. Runs inside every frame of the application page, in its own sealed-off
// script space ("deck" world): the website can't see it or call it, and it can't be tricked by the page.
// It reads the form, fills boxes Apply Deck tells it to, and reports what was filled. It never submits.
(() => {
  if (window.__deck) return;
  const host = location.hostname;
  // Never touch bot checks, cookie banners or ad frames.
  if (/captcha|cookiebot|consent|doubleclick|googletagmanager|recaptcha/i.test(host + location.pathname)) return;
  const post = (m) => { try { window.webkit.messageHandlers.deck.postMessage(m); } catch (e) {} };
  const frameId = Math.random().toString(36).slice(2, 10);
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const clean = (s) => (s || "").replace(/\s+/g, " ").trim();
  const visible = (el) => !!(el.offsetParent || el.getClientRects().length);

  // Many sites hide the real radio button or tick box and draw their own beside it. It counts when that drawn choice, with its words, is on screen.
  const shown = (el) => {
    if (visible(el)) return true;
    let p = el.parentElement;
    for (let d = 0; p && d < 5 && p.querySelectorAll("input, textarea, select").length === 1; d++, p = p.parentElement) if (visible(p) && textOf(p)) return true;
    return false;
  };

  // Some sites show "Yes" and "No" as buttons, with a hidden tick box behind them. Returns those buttons.
  function answerButtons(el) {
    if (visible(el)) return [];
    let p = el.parentElement;
    for (let d = 0; p && d < 3 && p.querySelectorAll("input, textarea, select").length === 1; d++, p = p.parentElement) {
      const b = [...p.querySelectorAll("button")].filter(visible);
      if (b.length) return b.length === 2 && b.every((x) => /^(yes|no)$/i.test(textOf(x))) ? b : [];
    }
    return [];
  }
  const pressed = (b) => b.getAttribute("aria-pressed") === "true" || b.getAttribute("aria-checked") === "true" || /(^|[_-])(active|selected|checked)/i.test(b.className);

  const CONSENT = /\b(i agree|agree to|acknowledge|consent|certify|attest|terms (of|and)|privacy (policy|notice)|accurate and complete|true and (complete|correct)|authori[sz]e .{0,40}(contact|text|sms|background))/i;
  const SKIP_INPUT = /captcha|g-recaptcha|h-captcha|iti-\d|__search-input/i;

  function textOf(node) { return node ? clean(node.innerText || node.textContent) : ""; }
  const CONTROL = 'input:not([type=hidden]), textarea, select, [role="combobox"], [contenteditable="true"]';
  // Words that say what kind of box it is, not what it asks for.
  const GENERIC = /^(select|search|choose|text ?(box|area|field)|input|enter( text| your answer)?|type( here| your answer( here)?)?|your answer|answer|start typing|please select|select an option)?[\s.…:*]*$/i;
  const byIds = (el, attr) => clean((el.getAttribute(attr) || "").split(/\s+/).filter(Boolean).map((x) => document.getElementById(x)).filter((n) => n && !el.contains(n)).map(textOf).join(" "));
  /** The label the site itself ties to a box. "" if there is none. */
  function ownLabel(el) {
    let t = "";
    if (el.id) { const l = document.querySelector('label[for="' + CSS.escape(el.id) + '"]'); if (l) t = textOf(l); }
    if (!t) { const l = el.closest("label"); if (l) t = textOf(l); }
    if (!t) t = byIds(el, "aria-labelledby");
    if (!t) { const a = clean(el.getAttribute("aria-label")); if (!GENERIC.test(a)) t = a; }
    return t;
  }
  /** Many sites print the question as plain text above the box and never tie the two together.
      Takes the text just before the box, and stops at the box before it, so it can't pick up another question. */
  function nearText(els) {
    let node = els[0];
    while (node.parentElement && !els.every((x) => node.contains(x))) node = node.parentElement;
    for (let d = 0; d < 9 && node.parentElement && !node.matches("form, main, body"); d++, node = node.parentElement) {
      const got = [];
      let blocked = false;
      for (let s = node.previousSibling; s; s = s.previousSibling) {
        if (s.nodeType === 3) { const t = clean(s.textContent); if (t) got.unshift(t); continue; }
        if (s.nodeType !== 1 || s.matches("script, style, button, h1, [role=alert]") || !visible(s)) continue;
        if (s.matches(CONTROL) || s.querySelector(CONTROL)) { blocked = true; break; }
        const t = textOf(s); if (!t) continue;
        const heading = s.matches("h2, h3, h4, h5, legend, [role=heading]");
        if (heading && got.length) break;   // the title of a whole section, not of this box
        got.unshift(t);
        if (heading) break;
      }
      const t = clean(got.join(" "));
      if (t.length > 2 && !GENERIC.test(t)) return t.length > 600 ? "…" + t.slice(-600) : t;
      if (blocked) return "";
    }
    return "";
  }
  /** label = what the box asks for. near = it came from the text beside the box, so treat it with more care. */
  function describe(el) {
    let t = ownLabel(el);
    if (t) return { label: t, near: false };
    if (el.placeholder && !GENERIC.test(el.placeholder) && !nearText([el])) return { label: clean(el.placeholder), near: false };
    t = nearText([el]);
    if (t) return { label: t, near: true };
    return { label: clean(el.title), near: false };
  }
  const labelOf = (el) => describe(el).label;
  /** The words beside one radio button or tick box. */
  function optionOf(el) {
    let t = ownLabel(el);
    for (let p = el.parentElement, d = 0; !t && p && d < 5 && p.querySelectorAll(CONTROL).length === 1; p = p.parentElement, d++) t = byIds(p, "aria-labelledby") || textOf(p);
    return t || clean(el.title) || (el.value && el.value !== "on" ? clean(el.value) : "");
  }
  function groupLabel(els) {
    const el = els[0], own = (t) => ({ label: t, near: false });
    const fs = el.closest("fieldset");
    if (fs) { const lg = fs.querySelector("legend"); if (lg && textOf(lg)) return own(textOf(lg)); }
    const g = el.closest('[role="group"],[role="radiogroup"]');
    if (g) { const t = byIds(g, "aria-labelledby") || clean(g.getAttribute("aria-label")); if (t) return own(t); }
    // Walk up until a container has text before the options.
    let p = el.parentElement;
    for (let d = 0; p && d < 5; d++, p = p.parentElement) {
      const lab = [...p.querySelectorAll(":scope > label, :scope > legend, :scope > .label, :scope > p, :scope > div > label")]
        .find((l) => !l.querySelector(CONTROL) && !els.some((x) => x.id && l.htmlFor === x.id) && textOf(l));
      if (lab) return own(textOf(lab));
    }
    const t = nearText(els);
    return t ? { label: t, near: true } : own(optionOf(el));
  }
  /** What a dropdown shows as chosen now. "" if nothing is. */
  function comboValue(el) {
    if (el.tagName !== "INPUT") { const t = textOf(el); return GENERIC.test(t) || /^(select|choose|please)\b/i.test(t) ? "" : t; }
    const ctl = el.closest('[class*="control"]') || el.parentElement;
    if (ctl && ctl.querySelector('[class*="placeholder"]')) return "";
    return (ctl && clean(ctl.innerText)) || clean(el.value);
  }
  // Boxes that belong to the website, not to the application: job search bars, site menus, newsletter sign-ups.
  const SITE_BOX = /\b(search|keywords?|job title, company|title, company|company or skill|find jobs|subscribe|newsletter|job alerts?)\b/i;
  function notApplication(el, ty) {
    if (ty === "search") return true;
    if (el.closest('[role="search"], form[action*="search" i], header, nav, footer')) return true;
    if (/^(q|query|s|search|keywords?)$/i.test(el.name || "")) return true;
    const own = ownLabel(el);
    // A dropdown you can type in often says "Search" inside. Judge it by its question instead.
    if (el.getAttribute("role") === "combobox") {
      if (own) return own.length < 60 && SITE_BOX.test(own);
      const near = nearText([el]);
      if (near) return /phone|mobile/i.test(near) && near.length < 60;   // the country code beside a phone number
    }
    // Only short labels: a long question can contain a word such as "search".
    return SITE_BOX.test([el.name, el.id, el.placeholder, el.getAttribute("aria-label"), own.length < 60 ? own : ""].join(" "));
  }
  // Context for a question card: the heading above the box, and any help text the site shows for it.
  function sectionOf(el) {
    let node = el;
    for (let d = 0; node && d < 12; d++) {
      let sib = node.previousElementSibling;
      while (sib) {
        const h = sib.matches("h1,h2,h3,h4,legend,[role=heading]") ? sib : sib.querySelector("h1,h2,h3,h4,legend,[role=heading]");
        if (h && textOf(h)) return textOf(h).slice(0, 80);
        sib = sib.previousElementSibling;
      }
      node = node.parentElement;
    }
    return "";
  }
  function hintOf(el, label) {
    const ids = el.getAttribute("aria-describedby");
    let t = ids ? ids.split(/\s+/).map((x) => textOf(document.getElementById(x))).join(" ") : "";
    if (!t) {
      const box = el.closest("div, li, p");
      const h = box && box.parentElement && box.parentElement.querySelector('[class*="help" i], [class*="hint" i], [class*="description" i], small');
      if (h && !h.contains(el)) t = textOf(h);
    }
    t = clean(t);
    return t && !label.includes(t) ? t.slice(0, 240) : "";
  }
  const isRequired = (el, label) => el.required || el.getAttribute("aria-required") === "true" || /[*✱]\s*$|[*✱]\s*\(|\(required\)/i.test(label);

  let fields = [];
  function scan() {
    fields = [];
    const seenGroups = new Set();
    const add = (f, el) => { const e0 = el || f.els[0]; f.section = sectionOf(e0); f.hint = hintOf(e0, f.label); f.site = host.replace(/^www\./, ""); f.key = frameId + ":" + fields.length; f.frame = frameId; f.required = !!f.required; (el || f.els[0]).dataset.deckKey = f.key; fields.push(f); };
    for (const el of document.querySelectorAll('input, textarea, select, [role="combobox"]')) {
      // Dropdowns built from plain page parts, with no real form box inside.
      if (!/^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName)) {
        if (el.querySelector("input, select") || el.getAttribute("aria-disabled") === "true" || !visible(el) || notApplication(el, "")) continue;
        const d = describe(el);
        if (!d.label) d.label = textOf(el).slice(0, 120);
        add({ kind: "combo", ...d, els: [el], required: isRequired(el, d.label), filled: !!comboValue(el), options: [] });
        continue;
      }
      const ty = (el.getAttribute("type") || (el.tagName === "SELECT" ? "select" : el.tagName === "TEXTAREA" ? "textarea" : "text")).toLowerCase();
      if (ty === "hidden" || ty === "submit" || ty === "button" || ty === "password" || el.disabled) continue;
      if (SKIP_INPUT.test(el.id + " " + el.name + " " + el.className)) continue;
      if (ty === "file") { add({ kind: "file", label: labelOf(el), els: [el], filled: !!(el.files && el.files.length) }); continue; }
      const choice = ty === "radio" || ty === "checkbox";
      if (!(choice ? shown(el) : visible(el))) continue;
      if (notApplication(el, ty)) continue;
      if (!(choice && !visible(el)) && (el.getAttribute("aria-hidden") === "true" || (el.tabIndex === -1 && !el.id))) continue;
      if (ty === "radio" || ty === "checkbox") {
        const buttons = answerButtons(el);
        if (buttons.length) {
          const own = ownLabel(el), near = own ? "" : nearText([el, ...buttons]), label = own || near;
          add({ kind: "radio", label, near: !own, els: [el], buttons, options: buttons.map(textOf), required: isRequired(el, label),
                filled: buttons.some(pressed) || el.checked, consent: CONSENT.test(label) });
          continue;
        }
        const name = el.name || el.id;
        if (seenGroups.has(name)) continue;
        seenGroups.add(name);
        const els = el.name ? [...document.querySelectorAll('input[name="' + CSS.escape(el.name) + '"]')].filter(shown) : [el];
        const single = ty === "checkbox" && els.length === 1;
        const one = single && optionOf(el);
        const { label, near } = one ? { label: one, near: false } : groupLabel(els);
        const options = els.map(optionOf);
        add({ kind: ty === "radio" ? "radio" : "check", label, near, els, options,
              required: els.some((x) => x.required) || isRequired(el, label), filled: els.some((x) => x.checked),
              consent: CONSENT.test(label) || options.some((o) => CONSENT.test(o)) });
        continue;
      }
      if (el.readOnly) continue;
      const { label, near } = describe(el);
      if (el.getAttribute("role") === "combobox" && el.tagName === "INPUT") {
        add({ kind: "combo", label, near, els: [el], required: isRequired(el, label), filled: !!comboValue(el), options: [] });
        continue;
      }
      if (el.tagName === "SELECT") {
        const opts = [...el.options].filter((o) => o.value !== "" && !/^(select|choose|--|please)/i.test(o.text.trim()));
        add({ kind: "select", label, near, els: [el], required: isRequired(el, label), options: opts.map((o) => clean(o.text)),
              filled: el.selectedIndex > 0 && el.value !== "" && opts.some((o) => o.selected) });
        continue;
      }
      add({ kind: ty === "textarea" ? "textarea" : "text", label, near, els: [el], required: isRequired(el, label), filled: !!el.value.trim() });
    }
    return fields.map(({ els, buttons, ...f }) => f);
  }
  const find = (key) => fields.find((f) => f.key === key);
  const mark = (el) => { el.style.outline = "2px solid #7ab32e"; el.style.outlineOffset = "1px"; };

  function setText(key, v) {
    const f = find(key); if (!f) return false;
    const el = f.els[0];
    const proto = el.tagName === "TEXTAREA" ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto, "value").set.call(el, v);
    for (const t of ["input", "change", "blur"]) el.dispatchEvent(new Event(t, { bubbles: true }));
    el.scrollIntoView({ block: "center", behavior: "smooth" });
    mark(el);
    return true;
  }
  function setSelect(key, text) {
    const f = find(key); if (!f) return false;
    const el = f.els[0];
    const o = [...el.options].find((x) => clean(x.text) === text); if (!o) return false;
    el.value = o.value; o.selected = true;
    for (const t of ["input", "change", "blur"]) el.dispatchEvent(new Event(t, { bubbles: true }));
    mark(el);
    return true;
  }
  function setGroup(key, texts) {
    const f = find(key); if (!f) return false;
    if (f.buttons) {
      const b = f.buttons.find((x) => texts.includes(textOf(x))); if (!b) return false;
      b.click(); mark(b.parentElement);
      return true;
    }
    let n = 0;
    f.els.forEach((el, i) => { if (texts.includes(f.options[i]) && !el.checked) { el.click(); n++; } });
    if (n) mark(f.els[0].closest("fieldset") || f.els[0].parentElement);
    return n > 0;
  }
  // Where to click, in the top page's coordinates (adds up the frames this one sits in).
  async function rect(key) {
    const f = find(key); if (!f) return null;
    const el = f.els[0];
    el.scrollIntoView({ block: "center" });
    await sleep(250);
    const r = el.getBoundingClientRect();
    let x = r.left + Math.min(r.width, 40) / 2 + 4, y = r.top + r.height / 2;
    try { let w = window; while (w !== w.top) { const fr = w.frameElement.getBoundingClientRect(); x += fr.left; y += fr.top; w = w.parent; } } catch (e) { return null; }
    return { x, y };
  }
  function openOptions(key) {
    const f = find(key); if (!f) return [];
    const el = f.els[0];
    const lb = document.getElementById(el.getAttribute("aria-controls") || "") ;
    const scope = lb || document;
    return [...scope.querySelectorAll('[class*="select__option"], [class*="-option"], [role="option"]')]
      .filter((o) => visible(o) && !o.closest(".iti__country-list")).map((o) => clean(o.innerText)).filter(Boolean);
  }
  function choose(key, text) {
    const f = find(key); if (!f) return false;
    const el = f.els[0];
    const lb = document.getElementById(el.getAttribute("aria-controls") || "") || document;
    const o = [...lb.querySelectorAll('[class*="select__option"], [class*="-option"], [role="option"]')].find((x) => visible(x) && clean(x.innerText) === text);
    if (!o) return false;
    o.dispatchEvent(new MouseEvent("mousedown", { bubbles: true, button: 0 }));
    o.dispatchEvent(new MouseEvent("mouseup", { bubbles: true, button: 0 }));
    o.click();
    mark(el.closest('[class*="control"]') || el);
    return true;
  }
  function typeText(t) { return document.execCommand("insertText", false, t); }
  function close(key) {
    const f = find(key); if (!f) return;
    const el = f.els[0];
    el.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", code: "Escape", keyCode: 27, bubbles: true }));
    el.blur();
  }
  function reveal(key) {
    const f = find(key); if (!f) return false;
    const el = f.els[0].closest("fieldset") || f.els[0].closest('[class*="control"]') || f.els[0];
    el.scrollIntoView({ block: "center", behavior: "smooth" });
    el.style.outline = "3px solid #e0a800"; el.style.outlineOffset = "2px";
    return true;
  }

  // Résumé and cover letter into the upload boxes, picked by each box's label.
  function attach(files) {
    const kindOf = (el) => {
      let t = [el.id, el.name, el.getAttribute("aria-label") || "", el.getAttribute("data-qa") || ""].join(" ");
      let p = el.parentElement;
      for (let d = 0; p && d < 6; d++, p = p.parentElement) {
        const txt = (p.innerText || "").slice(0, 300);
        if (/cover|resume|résumé|\bcv\b/i.test(txt)) { t += " " + txt; break; }
      }
      if (/cover/i.test(t) && !/resume|résumé|\bcv\b/i.test(t.replace(/cover[^|]{0,20}/ig, ""))) return "letter";
      if (/resume|résumé|\bcv\b/i.test(t)) return "resume";
      if (/cover/i.test(t)) return "letter";
      return "";
    };
    const make = (b64, name) => {
      const bin = atob(b64), u8 = new Uint8Array(bin.length);
      for (let k = 0; k < bin.length; k++) u8[k] = bin.charCodeAt(k);
      return new File([u8], name, { type: /\.pdf$/i.test(name) ? "application/pdf" : "application/vnd.openxmlformats-officedocument.wordprocessingml.document" });
    };
    const inputs = [...document.querySelectorAll('input[type="file"]')].filter((el) => !el.disabled && !(el.files && el.files.length));
    const out = [], used = new Set();
    for (const el of inputs) {
      let kind = kindOf(el);
      if (!kind && inputs.length === 1) kind = "resume";
      if (!kind || used.has(kind) || !files[kind]) continue;
      try {
        const dt = new DataTransfer(); dt.items.add(make(files[kind].b64, files[kind].name));
        el.files = dt.files;
        for (const t of ["input", "change"]) el.dispatchEvent(new Event(t, { bubbles: true }));
        used.add(kind); out.push(kind);
      } catch (e) {}
    }
    return out;
  }

  // Everything currently entered on the form, for the "What I sent" record.
  function snapshot() {
    scan();
    const out = [];
    for (const f of fields) {
      const el = f.els[0];
      let v = "";
      if (f.kind === "text" || f.kind === "textarea") v = el.value;
      else if (f.buttons) v = f.buttons.filter(pressed).map(textOf).join(", ");
      else if (f.kind === "select") v = el.selectedIndex >= 0 ? clean(el.options[el.selectedIndex].text) : "";
      else if (f.kind === "radio" || f.kind === "check") v = f.els.map((x, i) => (x.checked ? f.options[i] : "")).filter(Boolean).join(", ");
      else if (f.kind === "combo") v = f.filled ? comboValue(el) : "";
      else if (f.kind === "file") v = el.files && el.files.length ? [...el.files].map((x) => x.name).join(", ") : "";
      if (v && !/^select\.*$/i.test(v)) out.push({ label: f.label || "(no label)", value: v });
    }
    return out;
  }

  // "Fill" from Your details: put a value into the box the person clicked last, or else the box whose label matches.
  let lastBox = null, lastAt = 0;
  const typable = (el) => el && ((el.tagName === "INPUT" && !/^(hidden|submit|button|checkbox|radio|file|password)$/i.test(el.type)) || el.tagName === "TEXTAREA");
  document.addEventListener("focusin", (e) => { if (typable(e.target)) { lastBox = e.target; lastAt = Date.now(); } }, true);
  const focusedAt = () => (lastBox && lastBox.isConnected ? lastAt : 0);
  function putValue(el, v) {
    const proto = el.tagName === "TEXTAREA" ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto, "value").set.call(el, v);
    for (const t of ["input", "change", "blur"]) el.dispatchEvent(new Event(t, { bubbles: true }));
    el.scrollIntoView({ block: "center", behavior: "smooth" });
    mark(el);
  }
  function fillFocused(v) { if (!focusedAt()) return false; putValue(lastBox, v); return true; }
  function fillLabel(label, v) {
    const want = clean(label).toLowerCase();
    if (!fields.length) scan();
    const f = fields.find((x) => (x.kind === "text" || x.kind === "textarea") && !x.filled && clean(x.label).toLowerCase().replace(/\*/g, "").trim() === want)
           || fields.find((x) => (x.kind === "text" || x.kind === "textarea") && !x.filled && clean(x.label).toLowerCase().includes(want));
    if (!f) return false;
    putValue(f.els[0], v);
    return true;
  }

  // Browse: the one job this page is about. Empty title = the page does not show one job (a search page, a form, a home page).
  function readJob() {
    const page = clean(document.title + " " + [...document.querySelectorAll("h1, h2")].slice(0, 8).map(textOf).join(" "));
    const found = [];
    const walk = (x) => {
      if (Array.isArray(x)) return x.forEach(walk);
      if (!x || typeof x !== "object") return;
      if ([].concat(x["@type"] || []).includes("JobPosting")) found.push(x);
      if (x["@graph"]) walk(x["@graph"]);
    };
    for (const s of document.querySelectorAll('script[type="application/ld+json"]')) { try { walk(JSON.parse(s.textContent)); } catch (e) {} }
    const plain = (h) => clean(new DOMParser().parseFromString(String(h || "").replace(/<\/(p|li|h\d|div)>|<br[^>]*>/gi, "$& "), "text/html").body.textContent);
    const main = document.querySelector("main, article, [role=main]") || document.body;
    const body = clean(main.innerText).slice(0, 15000);
    if (found.length === 1) {
      const j = found[0], text = plain(plain(j.description));
      return { title: plain(j.title), company: plain((j.hiringOrganization || {}).name || (typeof j.hiringOrganization === "string" ? j.hiringOrganization : "")), text: (text.length > 300 ? text : body).slice(0, 15000), page };
    }
    if (found.length > 1) return { title: "", company: "", text: "", page };
    // No job data on the page: accept it only when the address and the words both look like one job.
    const h1 = [...document.querySelectorAll("h1")].filter(visible).map(textOf).filter(Boolean)[0] || "";
    const words = (body.match(/responsibilit|requirement|qualification|about (the|this) (role|job|position)|what you.ll do|who you are|experience/gi) || []).map((w) => w.toLowerCase());
    const address = /\/(jobs?|careers?|positions?|openings?|vacanc\w*|remote-jobs?)\/[^/]+/i.test(location.pathname) || /gh_jid|job_?id/i.test(location.search);
    if (h1 && h1.length < 140 && !/^application\b/i.test(h1) && address && body.length > 1200 && new Set(words).size >= 2) {
      const at = document.title.match(/(?: at | @ )([^|–—-]{2,60})/);
      const first = /greenhouse\.io|lever\.co|ashbyhq\.com|rippling\.com|workable\.com/.test(host) ? location.pathname.split("/")[1] : "";
      return { title: h1, company: clean(at ? at[1] : first), text: body, page };
    }
    return { title: "", company: "", text: "", page };
  }

  window.__deck = { readJob, scan, setText, setSelect, setGroup, rect, openOptions, choose, typeText, close, reveal, attach, snapshot, frameId, focusedAt, fillFocused, fillLabel };

  // Tell Apply Deck this frame is here, and again whenever the form grows (multi-step forms).
  const count = () => document.querySelectorAll(CONTROL).length;
  let last = 0, timer = 0;
  const hello = (type) => { const n = count(); if (type === "hello" || n >= last + 2) { last = n; post({ type, frame: frameId, inputs: n, url: location.href, main: window === window.top }); } };
  setTimeout(() => hello("hello"), 1200);
  new MutationObserver(() => { clearTimeout(timer); timer = setTimeout(() => hello("grew"), 1200); })
    .observe(document.documentElement, { childList: true, subtree: true });

  // The site says it has the application ("Thank you for applying"). Used to mark the job as sent, so it is not applied to twice.
  function saysApplied() {
    return /thank(s| you) for (applying|your application|submitting your application)|(your )?application (has been |was |is )?(successfully )?(submitted|received|sent)\b|(received|submitted) your application|you('|’)?(ve| have) (already |successfully )?applied/i.test(((document.body && document.body.innerText) || "").slice(0, 20000));
  }
  window.__deck.saysApplied = saysApplied;

  // Keep a copy of the form at the moment the person presses the site's Submit button.
  const isSubmit = (t) => t && t.closest && t.closest('button, input[type="submit"], [role="button"]');
  document.addEventListener("click", (e) => {
    const b = isSubmit(e.target);
    if (b && /submit|send application|apply now|finish|complete application/i.test(clean(b.innerText || b.value))) post({ type: "snap", frame: frameId, fields: snapshot(), url: location.href, done: saysApplied() });
  }, true);
  document.addEventListener("submit", () => post({ type: "snap", frame: frameId, fields: snapshot(), url: location.href, done: saysApplied() }), true);
})();
