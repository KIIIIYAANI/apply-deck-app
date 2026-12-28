// Fills in the short summary, keywords, pay and posted date for jobs in the deck that don't have them yet.
// One AI call for all of them (cheap); posted dates come straight from the job boards (no AI).
// Run: node deck/summarize.mjs
import fs from "fs";
import path from "path";
import { summarizeJobs } from "../lib/claude.mjs";

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const FILE = path.join(ROOT, "data", "jobs.json");
const jobs = JSON.parse(fs.readFileSync(FILE, "utf8"));
const inDeck = (j) => ["scored", "ready", "applied"].includes(j.status);

// Posted dates from the boards' public APIs.
const get = (u) => fetch(u, { signal: AbortSignal.timeout(15000) }).then((r) => (r.ok ? r.json() : null)).catch(() => null);
for (const j of Object.values(jobs).filter((j) => inDeck(j) && !j.postedAt)) {
  let t = null, src = "";
  const gh = j.id.match(/^gh-(.+)-(\d+)$/);
  const lv = j.id.match(/^lv-([^-]+)-(.+)$/);
  if (gh) { const d = await get(`https://boards-api.greenhouse.io/v1/boards/${gh[1]}/jobs/${gh[2]}`); t = d && Date.parse(d.first_published || d.updated_at); src = "greenhouse"; }
  else if (lv) { const d = await get(`https://api.lever.co/v0/postings/${lv[1]}/${lv[2]}`); t = d?.createdAt; src = "lever"; }
  else if (j.id.startsWith("ab-")) {
    const slug = (j.url || "").match(/ashbyhq\.com\/([^/]+)/)?.[1];
    const d = slug && (await get(`https://api.ashbyhq.com/posting-api/job-board/${slug}`));
    const x = d?.jobs?.find((k) => j.id.endsWith(k.id)); t = x && Date.parse(x.publishedAt); src = "ashby";
  }
  if (t) { j.postedAt = t; j.postedSource = src; }
}

const todo = Object.values(jobs).filter((j) => inDeck(j) && !j.summary);
if (todo.length) {
  const out = await summarizeJobs(todo);
  for (const s of out) {
    const j = jobs[s.id]; if (!j) continue;
    j.summary = s.summary; j.keywords = s.keywords.slice(0, 5);
    if (!j.pay && s.pay) j.pay = s.pay;
  }
}
fs.writeFileSync(FILE, JSON.stringify(jobs, null, 2));
console.log(`Summaries: ${todo.length} new. Dates checked.`);
