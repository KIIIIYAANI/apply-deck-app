// Résumé_GEN beta server: static files + a small JSON API. Data lives in ./data as JSON files.
import http from "node:http";
import fs from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import * as ai from "./lib/claude.mjs";
import { fetchListing, fetchQuestions } from "./lib/jobs.mjs";
import { runSweep } from "./lib/sweep.mjs";
import { sharedResumeFor } from "./lib/tracks.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const DATA = path.join(here, "data");
const PUB = path.join(here, "public");
const PORT = Number(process.env.PORT || 3127);

// ---------- tiny JSON store ----------
async function load(name, fallback) {
  try { return JSON.parse(await fs.readFile(path.join(DATA, `${name}.json`), "utf8")); } catch { return fallback; }
}
async function save(name, value) {
  await fs.mkdir(DATA, { recursive: true });
  await fs.writeFile(path.join(DATA, `${name}.json`), JSON.stringify(value, null, 2));
  return value;
}
const getJobs = () => load("jobs", {});
async function putJob(job) { const all = await getJobs(); all[job.id] = { ...all[job.id], ...job }; await save("jobs", all); return all[job.id]; }

async function requireProfile() {
  const p = await load("profile", null);
  if (!p) throw Object.assign(new Error("Do the notebook interview first so there's a profile to work from."), { status: 400 });
  return p;
}

async function tailorJob(job, profile, { fullResume = false } = {}) {
  // Real application questions, when the job board publishes them. A failure here shouldn't block the resume.
  const questions = await fetchQuestions(job).catch((e) => (console.warn(`Questions for ${job.id}: ${e.message}`), job.questions || []));
  // Reuse the shared resume for this kind of job when there is one: only the letter and answers are written.
  const { track, resume } = sharedResumeFor(job.title);
  const t = await ai.tailor(profile, `${job.title} at ${job.company}${job.location ? ` (${job.location})` : ""}\n\n${job.text}`, questions, { sharedResume: fullResume ? "" : resume });
  return putJob({ ...job, track, questions, listing: job.text, tailored: t, velocity: t.velocity, fit_score: t.fit_score, callback_score: t.callback_score, why: t.why, status: job.status === "sent" ? "sent" : "ready", updatedAt: Date.now() });
}

// ---------- routes ----------
const routes = {
  "GET /api/status": async () => ({ mock: ai.MOCK, provider: ai.PROVIDER, scorer: ai.SCORER, ...ai.providerStatus(), topics: ai.INTERVIEW_TOPICS }),

  "GET /api/profile": async () => ({ profile: await load("profile", null), transcript: await load("transcript", []) }),
  "POST /api/profile": async (b) => ({ profile: await save("profile", b.profile) }),

  // Interview: body {transcript:[{q,a}], focus?}
  "POST /api/interview/next": async (b) => ai.nextInterviewQuestion(b.transcript || [], b.focus),
  "POST /api/interview/finish": async (b) => {
    const prev = await load("transcript", []);
    const transcript = await save("transcript", [...prev, ...(b.transcript || [])]);
    const old = await load("profile", null);
    const made = await ai.compileProfile(transcript, old);
    // The AI never saw these private parts, so they come from the file on this Mac.
    const profile = { ...old, ...made, contact: made.contact.includes(ai.CONTACT_TOKEN) || !made.contact ? old?.contact || "" : made.contact, lifestyle: { ...old?.lifestyle, ...made.lifestyle } };
    return { profile: await save("profile", profile) };
  },

  // Paste a URL or text -> tailored resume + scores
  "POST /api/tailor": async (b) => {
    const profile = await requireProfile();
    let job;
    if (b.url) job = await fetchListing(b.url);
    else if (b.text?.trim()) job = { id: `paste-${Date.now()}`, platform: "pasted", company: "", title: b.text.trim().split("\n")[0].slice(0, 80), location: "", url: "", applyUrl: "", text: b.text };
    else throw Object.assign(new Error("Paste a job link or the listing text."), { status: 400 });
    return tailorJob(job, profile);
  },
  "POST /api/jobs/retailor": async (b) => {
    const job = (await getJobs())[b.id];
    if (!job) throw Object.assign(new Error("Job not found."), { status: 404 });
    return tailorJob(job, await requireProfile(), { fullResume: !!b.fullResume });
  },

  // Sweep: body {sources:["greenhouse:slug"], keywords:[], exclude:[], locations:[], tailorTop:3}
  "POST /api/sweep": async (b) => {
    const r = await runSweep(b);
    // No tailoring by default: the Apply Deck's Apply button prepares one job at a time (saves AI usage).
    const threshold = Number(b.threshold ?? 55);
    const profile = await requireProfile();
    const top = r.scored.filter((j) => j.velocity >= threshold).sort((a, c) => c.velocity - a.velocity).slice(0, Number(b.tailorTop ?? 0));
    for (const j of top) await tailorJob(j, profile);
    return { boardsChecked: r.boardsChecked, totalOpen: r.totalOpen, matchedFilters: r.matchedFilters, scored: r.scored.length, tailored: top.length, errors: r.errors };
  },

  "GET /api/jobs": async () => Object.values(await getJobs()).sort((a, c) => (c.velocity || 0) - (a.velocity || 0)),
  "POST /api/jobs/status": async (b) => putJob({ id: b.id, status: b.status, skipReason: b.reason || "", statusAt: Date.now() }),

  // Rehearsal: body {id, history:[{q,a}], round}
  "POST /api/rehearse": async (b) => {
    const job = (await getJobs())[b.id];
    if (!job) throw Object.assign(new Error("Job not found."), { status: 404 });
    const turn = await ai.rehearse(await requireProfile(), job, b.history || [], b.round || "recruiter screen");
    if (turn.story_to_save) {
      const stories = await load("stories", []);
      await save("stories", [...stories, { story: turn.story_to_save, job: `${job.title} at ${job.company}`, at: Date.now() }]);
    }
    return turn;
  },
  "GET /api/stories": async () => load("stories", []),
};

// ---------- server ----------
const TYPES = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".svg": "image/svg+xml" };

http
  .createServer(async (req, res) => {
    const url = new URL(req.url, "http://x");
    const key = `${req.method} ${url.pathname}`;
    if (routes[key]) {
      let body = {};
      if (req.method === "POST") {
        let raw = "";
        for await (const c of req) raw += c;
        try { body = raw ? JSON.parse(raw) : {}; } catch { body = {}; }
      }
      try {
        const out = await routes[key](body);
        res.writeHead(200, { "Content-Type": "application/json" }).end(JSON.stringify(out));
      } catch (e) {
        console.error(key, e);
        res.writeHead(e.status || 500, { "Content-Type": "application/json" }).end(JSON.stringify({ error: e.message || "Something went wrong." }));
      }
      return;
    }
    const file = path.join(PUB, url.pathname === "/" ? "index.html" : path.normalize(url.pathname));
    if (!file.startsWith(PUB)) return res.writeHead(403).end();
    try {
      const data = await fs.readFile(file);
      res.writeHead(200, { "Content-Type": TYPES[path.extname(file)] || "application/octet-stream" }).end(data);
    } catch {
      res.writeHead(404).end("Not found");
    }
  })
  .listen(PORT, () => {
    const s = ai.providerStatus();
    console.log(`Résumé_GEN running at http://localhost:${PORT}  (mode: ${ai.PROVIDER}${ai.SCORER ? `, sweep scoring: ${ai.SCORER}` : ""})${s.ok ? "" : `\n  ⚠ ${s.message}`}`);
  });
