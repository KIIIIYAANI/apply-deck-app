// Résumé_GEN beta front end. No framework: views are toggled sections.
const $ = (id) => document.getElementById(id);
const esc = (s = "") => String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);

async function api(path, body) {
  const r = await fetch(path, body ? { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) } : {});
  const data = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(data.error || `Request failed (${r.status})`);
  return data;
}

async function busy(btn, hintEl, msg, fn) {
  btn.disabled = true;
  if (hintEl) { hintEl.classList.remove("err"); hintEl.textContent = msg; }
  try { return await fn(); }
  catch (e) { if (hintEl) { hintEl.classList.add("err"); hintEl.textContent = e.message; } else alert(e.message); }
  finally { btn.disabled = false; }
}

// ---------- navigation ----------
function show(view) {
  document.querySelectorAll(".view").forEach((v) => v.classList.toggle("on", v.id === `view-${view}`));
  document.querySelectorAll("#nav button").forEach((b) => b.classList.toggle("on", b.dataset.view === view));
  if (view === "ready") renderReady();
  if (view === "rehearse") loadRehearsalJobs();
  if (view === "profile") renderProfile();
}
$("nav").addEventListener("click", (e) => e.target.dataset.view && show(e.target.dataset.view));

// ---------- voice ----------
const SR = window.SpeechRecognition || window.webkitSpeechRecognition;
function pushToTalk(button, textarea) {
  if (!SR) { button.disabled = true; button.title = "Voice isn't supported in this browser. Try Chrome or Safari."; return; }
  let rec = null, base = "";
  const start = (e) => {
    e.preventDefault();
    if (rec) return;
    rec = new SR();
    rec.continuous = true; rec.interimResults = true; rec.lang = "en-US";
    base = textarea.value ? textarea.value.trimEnd() + " " : "";
    rec.onresult = (ev) => {
      let text = "";
      for (const r of ev.results) text += r[0].transcript;
      textarea.value = base + text;
    };
    rec.onend = () => { rec = null; button.classList.remove("live"); };
    rec.onerror = () => { rec = null; button.classList.remove("live"); };
    rec.start();
    button.classList.add("live");
  };
  const stop = () => rec && rec.stop();
  button.addEventListener("pointerdown", start);
  button.addEventListener("pointerup", stop);
  button.addEventListener("pointerleave", stop);
}
function speak(text, enabled) {
  if (!enabled || !text || !window.speechSynthesis) return;
  speechSynthesis.cancel();
  const u = new SpeechSynthesisUtterance(text);
  u.rate = 1.02;
  speechSynthesis.speak(u);
}

// ---------- velocity meter ----------
function meter(v = 0, fit, cb) {
  const n = Math.round((v / 99) * 16);
  const col = (i) => (i < 9 ? "#3ddc6a" : i < 13 ? "#f2c230" : "#ff5a4a");
  const dyn = v >= 86 ? "fff" : v >= 70 ? "f" : v >= 55 ? "mf" : v >= 39 ? "mp" : "pp";
  return `<div class="meter">
    <div class="row"><span>VELOCITY · ${dyn}</span><span class="num">${Math.round(v)}</span></div>
    <div class="leds">${Array.from({ length: 16 }, (_, i) => `<i style="background:${i < n ? col(i) : ""}"></i>`).join("")}</div>
    <div class="dyn"><span>pp</span><span>mp</span><span>f</span><span>fff</span></div>
    ${fit != null ? `<div class="sub"><span>Fit for you ${fit}</span><span>Callback ${cb}</span></div>` : ""}
  </div>`;
}

// ---------- tiny markdown ----------
function md(src = "") {
  const inline = (s) => esc(s).replace(/\*\*(.+?)\*\*/g, "<b>$1</b>").replace(/\*(.+?)\*/g, "<i>$1</i>");
  let html = "", inList = false;
  for (const line of src.split("\n")) {
    const l = line.trim();
    if (/^[-*•] /.test(l)) { if (!inList) { html += "<ul>"; inList = true; } html += `<li>${inline(l.slice(2))}</li>`; continue; }
    if (inList) { html += "</ul>"; inList = false; }
    if (l.startsWith("### ")) html += `<h3>${inline(l.slice(4))}</h3>`;
    else if (l.startsWith("## ")) html += `<h2>${inline(l.slice(3))}</h2>`;
    else if (l.startsWith("# ")) html += `<h1>${inline(l.slice(2))}</h1>`;
    else if (l) html += `<p>${inline(l)}</p>`;
  }
  return html + (inList ? "</ul>" : "");
}

// ---------- 1. notebook interview ----------
const nb = { transcript: [], current: null, focus: null, afterFinish: null };

function nbRenderLog() {
  $("nb-log").innerHTML = nb.transcript.map((t) => `<div class="q">${esc(t.q)}</div><p class="a">${esc(t.a)}</p>`).join("");
}
async function nbAsk() {
  const q = await api("/api/interview/next", { transcript: nb.transcript, focus: nb.focus });
  if (q.done) { nb.current = null; $("nb-q").textContent = "That's everything I need for now. Press “Finish and build profile.”"; $("nb-margin").textContent = "nice work"; $("nb-answer").hidden = true; return; }
  nb.current = q;
  $("nb-answer").hidden = false;
  $("nb-q").textContent = q.question;
  $("nb-margin").textContent = q.margin_note;
  speak(q.question, $("nb-speak").checked);
  $("nb-answer").focus();
}
function nbRecord() {
  const a = $("nb-answer").value.trim();
  if (!nb.current || !a) return false;
  nb.transcript.push({ q: nb.current.question, a });
  $("nb-answer").value = "";
  nbRenderLog();
  return true;
}
$("nb-next").onclick = () =>
  busy($("nb-next"), $("nb-hint"), "Thinking of the next question…", async () => {
    if (nb.current && !nbRecord()) throw new Error("Write or say an answer first.");
    await nbAsk();
    $("nb-hint").textContent = `${nb.transcript.length} answers so far`;
  });
$("nb-finish").onclick = () =>
  busy($("nb-finish"), $("nb-hint"), "Typing up your profile…", async () => {
    nbRecord();
    if (!nb.transcript.length) throw new Error("Answer at least one question first.");
    await api("/api/interview/finish", { transcript: nb.transcript });
    nb.transcript = []; nbRenderLog();
    const after = nb.afterFinish; nb.focus = null; nb.afterFinish = null;
    if (after) { $("nb-hint").textContent = "Profile updated. Re-tailoring…"; await after(); show("ready"); }
    else show("profile");
  });
pushToTalk($("nb-mic"), $("nb-answer"));

function startRefine(job) {
  nb.focus = job.tailored?.refine_focus || (job.tailored?.gaps || []).join(", ");
  nb.transcript = []; nbRenderLog();
  nb.afterFinish = () => api("/api/jobs/retailor", { id: job.id });
  show("notebook");
  $("nb-hint").textContent = `Refinement round for ${job.title}: ${nb.focus}`;
  nbAsk();
}

// ---------- 2. ready to send ----------
let jobsCache = [];
async function renderReady() {
  jobsCache = await api("/api/jobs");
  const f = $("rd-filter").value;
  const list = jobsCache.filter((j) => f === "all" || j.status === f);
  $("rd-list").innerHTML = list.length
    ? list.map(card).join("")
    : `<div class="empty">${f === "ready" ? "Nothing ready yet. Paste a job or run a sweep." : "Nothing here."}</div>`;
}
$("rd-filter").onchange = renderReady;

function card(j) {
  const t = j.tailored;
  return `<article class="card" data-id="${esc(j.id)}">
    <div>
      <h3>${esc(t?.job_title || j.title)}</h3>
      <div class="co">${esc(t?.company || j.company)} ${j.location ? "· " + esc(j.location) : ""} · <span class="tag">${esc(j.platform)}</span> <span class="tag">${esc(j.status)}</span></div>
      <div class="why">${esc(j.why || "")}</div>
      ${t?.gaps?.length ? `<div class="gaps">gaps: ${esc(t.gaps.join(", "))}</div>` : ""}
      ${t?.career_fit ? `<p>${esc(t.career_fit)}</p>` : ""}
      <div class="actions">
        ${t ? `<button data-act="view">View resume</button>` : `<button data-act="tailor">Tailor this one</button>`}
        ${j.applyUrl ? `<button data-act="apply">Open application</button>` : ""}
        ${j.status !== "sent" ? `<button data-act="sent" class="primary">Mark sent</button>` : ""}
        ${t ? `<button data-act="refine">Turn it up (refine)</button>` : ""}
        <button data-act="rehearse">Rehearse</button>
        ${j.status !== "skipped" ? `<button data-act="skip">Skip</button>` : ""}
      </div>
    </div>
    ${meter(j.velocity, j.fit_score, j.callback_score)}
  </article>`;
}

$("rd-list").addEventListener("click", async (e) => {
  const act = e.target.dataset.act;
  if (!act) return;
  const id = e.target.closest(".card").dataset.id;
  const job = jobsCache.find((j) => j.id === id);
  if (act === "view") openDoc(job);
  if (act === "apply") { openDoc(job); window.open(job.applyUrl, "_blank", "noopener"); }
  if (act === "sent") { await api("/api/jobs/status", { id, status: "sent" }); renderReady(); }
  if (act === "skip") {
    const reason = prompt("Why skip? (optional, helps future sweeps)") ?? null;
    if (reason === null) return;
    await api("/api/jobs/status", { id, status: "skipped", reason }); renderReady();
  }
  if (act === "tailor") busy(e.target, null, "", async () => { await api("/api/jobs/retailor", { id }); renderReady(); });
  if (act === "refine") startRefine(job);
  if (act === "rehearse") { show("rehearse"); await loadRehearsalJobs(); $("rh-job").value = id; }
});

let docJob = null, docTab = "resume", docText = "";
function openDoc(job) {
  const t = job.tailored;
  docJob = job;
  $("doc-note").innerHTML = `<b>Note to you, not the recruiter</b>${esc(t.applicant_note).replace(/\n/g, "<br>")}
    <b>Why this fits your path</b>${esc(t.career_fit)}
    <b>Score</b>${t.velocity}/99 · ${esc(t.why)}`;
  showDocTab("resume");
  $("doc").showModal();
}
function showDocTab(tab) {
  const t = docJob.tailored;
  docTab = tab;
  document.querySelectorAll("#doc-tabs button").forEach((b) => b.classList.toggle("on", b.dataset.tab === tab));
  const box = $("doc-resume");
  if (tab === "resume") {
    docText = t.resume_markdown;
    box.innerHTML = md(docText);
  } else if (tab === "letter") {
    docText = t.cover_letter || "";
    box.innerHTML = docText
      ? `<div class="letter">${docText.split(/\n{2,}/).map((p) => `<p>${esc(p).replace(/\n/g, "<br>")}</p>`).join("")}</div>`
      : `<p class="empty">No cover letter yet. Close this and press <b>Tailor again</b> on the card.</p>`;
  } else {
    const qs = t.screening_answers || [];
    docText = qs.map((q) => `${q.question}\n${q.needs_you ? "[answer this yourself]" : q.answer}`).join("\n\n");
    const fromForm = qs.some((q) => q.from_form);
    box.innerHTML = !qs.length
      ? `<p class="empty">No answers yet. Close this and press <b>Tailor again</b> on the card.</p>`
      : `<p class="hint">${fromForm ? "From this job's application form." : "This board doesn't publish its questions, so these are likely ones."} Paste each answer into the matching box.</p>` +
        qs.map((q, i) => `<div class="qa${q.needs_you ? " you" : ""}">
          <h3>${esc(q.question)}</h3>
          ${q.needs_you ? `<p class="you-tag">You answer this one</p>` : `<p>${esc(q.answer).replace(/\n/g, "<br>")}</p><button data-copy="${i}">Copy answer</button>`}
          ${q.note ? `<p class="qnote">${esc(q.note)}</p>` : ""}
        </div>`).join("");
  }
  $("doc-copy").textContent = { resume: "Copy resume", letter: "Copy letter", questions: "Copy all answers" }[tab];
  box.scrollTop = 0;
}
$("doc-tabs").onclick = (e) => { if (e.target.dataset.tab) showDocTab(e.target.dataset.tab); };
$("doc-resume").onclick = async (e) => {
  const i = e.target.dataset?.copy;
  if (i === undefined) return;
  await navigator.clipboard.writeText(docJob.tailored.screening_answers[i].answer);
  e.target.textContent = "Copied";
  setTimeout(() => (e.target.textContent = "Copy answer"), 1500);
};
$("doc-close").onclick = () => $("doc").close();
$("doc-print").onclick = () => window.print();
$("doc-copy").onclick = async () => { await navigator.clipboard.writeText(docText); $("doc-copy").textContent = "Copied"; setTimeout(() => showDocTab(docTab), 1500); };

// ---------- 3. paste a job ----------
$("tl-go").onclick = () =>
  busy($("tl-go"), $("tl-hint"), "Reading the listing and tailoring your resume… (this can take a minute)", async () => {
    const job = await api("/api/tailor", { url: $("tl-url").value.trim() || undefined, text: $("tl-text").value });
    $("tl-url").value = ""; $("tl-text").value = ""; $("tl-hint").textContent = "";
    show("ready");
    openDoc(job);
  });

// ---------- 4. sweep ----------
const list = (id) => $(id).value.split(/[,\n]/).map((s) => s.trim()).filter(Boolean);
try { const saved = JSON.parse(localStorage.getItem("sweep") || "{}"); for (const k in saved) if ($(k)) $(k).value = saved[k]; } catch {}
$("sw-go").onclick = () =>
  busy($("sw-go"), $("sw-hint"), "Sweeping boards, scoring matches and tailoring the best ones…", async () => {
    try { localStorage.setItem("sweep", JSON.stringify(Object.fromEntries(["sw-sources", "sw-keywords", "sw-exclude", "sw-locations", "sw-threshold"].map((k) => [k, $(k).value])))); } catch {}
    const r = await api("/api/sweep", {
      sources: list("sw-sources"), keywords: list("sw-keywords"), exclude: list("sw-exclude"), locations: list("sw-locations"),
      threshold: Number($("sw-threshold").value), tailorTop: 3,
    });
    $("sw-hint").textContent = `Checked ${r.boardsChecked} boards · ${r.totalOpen} open roles · ${r.matchedFilters} new matches · ${r.scored} scored · ${r.tailored} tailored and ready.${r.errors.length ? " Problems: " + r.errors.join("; ") : ""}`;
  });

// ---------- 5. rehearsal ----------
const rh = { history: [], current: null };
async function loadRehearsalJobs() {
  jobsCache = await api("/api/jobs");
  const keep = $("rh-job").value;
  $("rh-job").innerHTML = jobsCache.map((j) => `<option value="${esc(j.id)}">${esc(j.tailored?.job_title || j.title)} · ${esc(j.tailored?.company || j.company)}</option>`).join("") || `<option value="">No jobs yet</option>`;
  if (keep) $("rh-job").value = keep;
  const stories = await api("/api/stories");
  $("rh-stories").innerHTML = stories.map((s) => `<li>${esc(s.story)} <small>(${esc(s.job)})</small></li>`).join("") || "<li>Strong answers from rehearsals collect here.</li>";
}
function rhRender() {
  $("rh-log").innerHTML = rh.history.map((t) => `<div class="q">${esc(t.q)}</div><p class="a">${esc(t.a)}</p>${t.fb ? `<p class="fb">${esc(t.fb)}</p>` : ""}`).join("");
}
async function rhTurn() {
  const turn = await api("/api/rehearse", { id: $("rh-job").value, history: rh.history.map(({ q, a }) => ({ q, a })), round: $("rh-round").value });
  if (rh.history.length && turn.feedback) rh.history[rh.history.length - 1].fb = `${turn.feedback}${turn.answer_rating ? ` (${turn.answer_rating}/99)` : ""}`;
  rhRender();
  if (turn.done) { rh.current = null; $("rh-q").textContent = "That's the end of this round."; $("rh-answer").hidden = true; loadRehearsalJobs(); return; }
  rh.current = turn.next_question;
  $("rh-answer").hidden = false;
  $("rh-q").textContent = turn.next_question;
  speak(turn.next_question, $("rh-speak").checked);
  loadRehearsalJobs();
}
$("rh-start").onclick = () => busy($("rh-start"), null, "", async () => {
  if (!$("rh-job").value) throw new Error("Add a job first (paste one or run a sweep).");
  rh.history = []; rhRender(); await rhTurn();
});
$("rh-send").onclick = () => busy($("rh-send"), null, "", async () => {
  const a = $("rh-answer").value.trim();
  if (!rh.current) throw new Error("Press Start first.");
  if (!a) throw new Error("Answer first (hold the mic or type).");
  rh.history.push({ q: rh.current, a }); $("rh-answer").value = ""; rhRender();
  await rhTurn();
});
pushToTalk($("rh-mic"), $("rh-answer"));

// ---------- 6. profile ----------
async function renderProfile() {
  const { profile: p } = await api("/api/profile");
  $("pf-json").value = p ? JSON.stringify(p, null, 2) : "";
  if (!p) { $("pf-view").innerHTML = `<div class="empty">No profile yet. Start in the Notebook.</div>`; return; }
  $("pf-view").innerHTML = `<h1>${esc(p.name)}</h1><p><i>${esc(p.headline)}</i><br>${esc(p.location)} ${p.contact ? "· " + esc(p.contact) : ""}</p>
    <p>${esc(p.summary)}</p>
    <h2>Experience</h2>${p.experience.map((x) => `<p><b>${esc(x.title)}</b>, ${esc(x.company)} <small>${esc(x.dates)}</small></p><ul>${x.highlights.map((h) => `<li>${esc(h)}</li>`).join("")}</ul>`).join("")}
    <h2>Skills</h2><p>${esc(p.skills.join(" · "))}</p>
    ${p.projects.length ? `<h2>Projects</h2>${p.projects.map((x) => `<p><b>${esc(x.name)}</b>: ${esc(x.description)}</p>`).join("")}` : ""}
    <h2>Where you're headed</h2><p>${esc(p.career_goals.join(" · "))}</p><p>Enjoys: ${esc(p.enjoys.join(", "))}<br>Industries: ${esc(p.industries.join(", "))}</p>
    <h2>Lifestyle</h2><p>${esc(p.lifestyle.work_setup)} · ${esc(p.lifestyle.locations.join(", "))} · floor ${esc(p.lifestyle.salary_floor)}${p.lifestyle.dealbreakers.length ? ` · no ${esc(p.lifestyle.dealbreakers.join(", "))}` : ""}</p>`;
}
$("pf-edit").onclick = () => { $("pf-json").hidden = false; $("pf-save").hidden = false; };
$("pf-save").onclick = () => busy($("pf-save"), null, "", async () => {
  let profile;
  try { profile = JSON.parse($("pf-json").value); } catch { throw new Error("That text isn't valid JSON. Check for a missing comma or quote."); }
  await api("/api/profile", { profile });
  $("pf-json").hidden = true; $("pf-save").hidden = true; renderProfile();
});

// ---------- boot ----------
(async () => {
  const s = await api("/api/status");
  $("mode").textContent = { demo: "demo mode · canned answers", api: "live · API key", subscription: "live · your Claude plan" }[s.provider] + (s.scorer ? ` · sweep scoring: ${s.scorer}` : "");
  if (!s.ok) { $("nb-hint").classList.add("err"); $("nb-hint").textContent = s.message; return; }
  nbAsk().catch((e) => { $("nb-hint").classList.add("err"); $("nb-hint").textContent = e.message; });
})();
