// Builds the files the Apply Deck shows: one folder per job with a resume and a cover letter (Word),
// plus manifest.json listing every job that's ready to apply to.
// Run: node deck/build-manifest.mjs        (the Deck runs this when it opens and after each search)
import fs from "fs";
import path from "path";
import os from "os";
import { execFileSync } from "child_process";
import { trackOf } from "../lib/tracks.mjs";
import { industryOf } from "../lib/jobs.mjs";
import { payTargets, goalScores } from "../lib/goals.mjs";
import { creativeOf } from "../lib/creative.mjs";

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const DATA = path.join(ROOT, "data");
const OUT = path.join(ROOT, "exports", "applications");
// A new user has no files yet: start empty.
const read = (f) => (fs.existsSync(path.join(DATA, f)) ? JSON.parse(fs.readFileSync(path.join(DATA, f), "utf8")) : {});
const jobs = read("jobs.json"), profile = read("profile.json");
const tracks = fs.existsSync(path.join(DATA, "tracks.json")) ? JSON.parse(fs.readFileSync(path.join(DATA, "tracks.json"), "utf8")) : {};


// ---- Markdown resume -> simple HTML -> Word ----
const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
const inline = (s) => esc(s).replace(/\*\*(.+?)\*\*/g, "<b>$1</b>");
// Laid out to fit one page: skills and education run on one line each, and a job's dates sit on its title line.
const ONE_LINE = /^(skills|core skills|education|tools|certifications)/i;
export function mdToHtml(md) {
  const lines = md.split("\n");
  let h = "", list = false, section = "";
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const li = line.match(/^\s*[-•] (.*)/);
    if (!li && list) { h += "</ul>"; list = false; }
    if (li && ONE_LINE.test(section)) {
      // Gather this run of bullets into one line separated by dots.
      const items = [li[1]];
      while (i + 1 < lines.length && /^\s*[-•] /.test(lines[i + 1])) items.push(lines[++i].replace(/^\s*[-•] /, ""));
      h += `<p>${items.map(inline).join(" · ")}</p>`;
    } else if (li) { if (!list) { h += "<ul>"; list = true; } h += `<li>${inline(li[1])}</li>`; }
    else if (line.startsWith("# ")) h += `<h1>${inline(line.slice(2))}</h1>`;
    else if (line.startsWith("## ")) { section = line.slice(3).trim(); h += `<h2>${inline(section)}</h2>`; }
    else if (line.startsWith("### ")) {
      // "### Job title" followed by a short date line -> "Job title — 2018 to present" on one line.
      const next = (lines[i + 1] || "").trim();
      const isDate = next && !/^[-•#]/.test(next) && next.length <= 40;
      h += `<p class="role"><b>${inline(line.slice(4))}</b>${isDate ? ` <span class="when">— ${inline(next)}</span>` : ""}</p>`;
      if (isDate) i++;
    }
    else if (line.trim()) h += `<p>${inline(line)}</p>`;
  }
  return list ? h + "</ul>" : h;
}
const CSS = "body{font-family:Calibri,Arial;font-size:10.5px;line-height:1.15}h1{font-size:17px;margin:0}" +
  "h2{font-size:11.5px;border-bottom:1px solid #999;margin:7px 0 2px 0}p{margin:0 0 2px 0}p.role{margin:4px 0 0 0}" +
  ".when{color:#555}ul{margin:0;padding-left:14px}li{margin:0}";
function toDocx(html, file) {
  const tmp = path.join(os.tmpdir(), `deck-${process.pid}-${Math.random().toString(36).slice(2)}.html`);
  fs.writeFileSync(tmp, `<html><head><meta charset="utf-8"><style>${CSS}</style></head><body>${html}</body></html>`);
  execFileSync("textutil", ["-convert", "docx", "-output", file, tmp]);
  fs.unlinkSync(tmp);
  setMargins(file);
}
// textutil writes no page settings, so Word falls back to wide margins. Set US Letter with 0.7" margins (1008 twips).
function setMargins(file) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "deck-docx-"));
  fs.mkdirSync(path.join(dir, "word"));
  const xml = execFileSync("unzip", ["-p", file, "word/document.xml"]).toString("utf8");
  const sect = '<w:sectPr><w:pgSz w:w="12240" w:h="15840"/><w:pgMar w:top="1008" w:right="1008" w:bottom="1008" w:left="1008" w:header="720" w:footer="720" w:gutter="0"/></w:sectPr>';
  fs.writeFileSync(path.join(dir, "word", "document.xml"), xml.replace(/<w:sectPr>.*?<\/w:sectPr>|<w:sectPr\/>/s, sect));
  execFileSync("zip", ["-q", file, "word/document.xml"], { cwd: dir });
  fs.rmSync(dir, { recursive: true, force: true });
}
const name = profile.name || "Applicant";
const contactStr = typeof profile.contact === "string" ? profile.contact : [profile.contact?.phone, profile.contact?.email].filter(Boolean).join(" · ");
const email = (contactStr.match(/[\w.+-]+@[\w-]+\.[\w.]+/) || [""])[0];
const phone = (contactStr.match(/\+?\d[\d\s().-]{8,}\d/) || [""])[0];
const contact = [profile.location, phone, email].filter(Boolean).join(" · ");
function letterHtml(letter) {
  const today = new Date().toLocaleDateString("en-US", { month: "long", day: "numeric", year: "numeric" });
  return `<p><b>${esc(name)}</b>${contact ? "<br>" + esc(contact) : ""}</p><p>${today}</p>` +
    letter.split(/\n\s*\n/).map((p) => `<p>${esc(p).replace(/\n/g, "<br>")}</p>`).join("");
}
const folderName = (j) => `${j.company} - ${j.title}`.replace(/[\/:*?"<>|]/g, "-").replace(/\s+/g, " ").slice(0, 80).trim();
const prettyCompany = (c = "") => (c.length > 2 && c === c.toLowerCase() ? c[0].toUpperCase() + c.slice(1) : c);

// "62000-65000" -> "$62k–65k/yr (≈$30–31/hr)"; "20-21" -> "$20–21/hr". Text that already reads well is kept.
function prettyPay(p = "") {
  p = String(p).trim();
  const m = p.replace(/[$,\s]/g, "").match(/^(\d+(?:\.\d+)?)(?:-(\d+(?:\.\d+)?))?$/);
  if (!m) return p;
  const lo = +m[1], hi = m[2] ? +m[2] : lo;
  const span = (a, b, f) => (a === b ? f(a) : `${f(a)}–${f(b).replace("$", "")}`);
  if (hi < 300) return `${span(lo, hi, (n) => `$${n}`)}/hr`;
  const k = (n) => `$${Math.round(n / 1000)}k`, hr = (n) => `$${Math.round(n / 2080)}`;
  return `${span(lo, hi, k)}/yr (≈${span(lo, hi, hr)}/hr)`;
}

// Unpaid roles: "Volunteer" in the title or pay, or the listing says it's a volunteer/unpaid position.
// (Perks like "paid volunteer days" don't count.)
function isVolunteer(j) {
  if (/\b(volunteer|unpaid)\b/i.test(`${j.title} ${j.pay || ""}`)) return true;
  const t = String(j.listing || j.text || "").slice(0, 6000);
  return /\b(this is an? |is an? )?(unpaid|volunteer|pro bono) (position|role|opportunity|internship|basis)\b|\bno (monetary )?compensation\b/i.test(t);
}

// Top of the pay range as dollars per hour, for sorting ("$55k–70k/yr" -> 33.7). null when not listed.
function hourly(p = "") {
  const nums = String(p).replace(/,/g, "").match(/\d+(\.\d+)?\s*k?/gi);
  if (!nums) return null;
  const vals = nums.map((n) => parseFloat(n) * (/k/i.test(n) ? 1000 : 1)).filter((n) => n >= 7);
  if (!vals.length) return null;
  const hi = Math.max(...vals);
  if (/month|mo\b/i.test(p) && hi > 300) return Math.round((hi * 12 / 2080) * 10) / 10;
  return hi >= 300 ? Math.round((hi / 2080) * 10) / 10 : hi;
}

fs.mkdirSync(OUT, { recursive: true });
const TARGETS = payTargets(profile);
const cards = [];
for (const j of Object.values(jobs)) {
  if (!["scored", "ready", "applied"].includes(j.status)) continue;
  const extra = { summary: j.summary || "", keywords: j.keywords || [], listingUrl: j.url || j.applyUrl || "",
    industry: industryOf({ ...j, text: j.listing || j.text }), payHourly: hourly(j.pay), volunteer: isVolunteer(j), ...(j.appliedAt ? { appliedAt: j.appliedAt } : {}), ...(j.foundAt ? { foundAt: j.foundAt } : {}),
    ...goalScores(j, TARGETS, hourly(j.pay)), creative: creativeOf(j) };
  if (!j.tailored) {
    // Found and scored but not prepared yet: the Deck shows an Apply button that prepares it.
    cards.push({ id: j.id, company: prettyCompany(j.company), title: j.title, track: trackOf(j.title), pay: prettyPay(j.pay),
      callback: j.callback_score ?? null, fit: j.fit_score ?? null, postedAt: j.postedAt || null, postedSource: j.postedSource || j.platform || "",
      sharedResume: false, applyUrl: j.applyUrl || j.url || "", status: j.status === "applied" ? "applied" : "scored", resume: "", letter: "", folder: "", answers: [], ...extra });
    continue;
  }
  const track = j.track || trackOf(j.title);
  const dir = path.join(OUT, folderName({ ...j, company: prettyCompany(j.company) }));
  fs.mkdirSync(dir, { recursive: true });
  const resumeFile = path.join(dir, `${name} - Resume.docx`);
  const letterFile = path.join(dir, `${name} - Cover Letter.docx`);
  // A job uses its own tailored resume; if it has none, the shared resume for its kind of job.
  const md = j.tailored.resume_markdown || tracks[track];
  const stamp = String(j.updatedAt || 0);
  const stampFile = path.join(dir, ".built");
  const fresh = fs.existsSync(stampFile) && fs.readFileSync(stampFile, "utf8") === stamp && fs.existsSync(resumeFile) && fs.existsSync(letterFile);
  if (!fresh) {
    if (md) toDocx(mdToHtml(md), resumeFile);
    if (j.tailored.cover_letter) toDocx(letterHtml(j.tailored.cover_letter), letterFile);
    fs.writeFileSync(stampFile, stamp);
  }
  cards.push({
    id: j.id,
    company: prettyCompany(j.company),
    title: j.title,
    track,
    pay: prettyPay(j.pay),
    callback: j.callback_score ?? null,
    fit: j.fit_score ?? null,
    postedAt: j.postedAt || null,
    postedSource: j.postedSource || j.platform || "",
    sharedResume: !!j.tailored.resume_shared,
    applyUrl: j.applyUrl || j.url || "",
    status: j.status,
    ...extra,
    resume: fs.existsSync(resumeFile) ? resumeFile : "",
    letter: fs.existsSync(letterFile) ? letterFile : "",
    folder: dir,
    answers: (j.tailored.screening_answers || []).map((q) => ({ q: q.question, a: q.answer || "", you: !!q.needs_you && !q.answer })),
    ...extra,
  });
}
cards.sort((a, b) => (a.status === "applied") - (b.status === "applied") || (b.callback ?? 0) - (a.callback ?? 0));
const basics = [
  ["Name", profile.name || ""], ["Email", email], ["Phone", phone], ["City", profile.location],
  ...Object.entries(profile.form_defaults || {}).map(([k, v]) => [k.replace(/_/g, " "), v]),
].filter(([, v]) => v);
fs.writeFileSync(path.join(OUT, "manifest.json"), JSON.stringify({ builtAt: Date.now(), basics, cards }, null, 2));
console.log(`Apply Deck: ${cards.length} jobs in ${OUT}`);
