// Shortens any resume (shared or job-specific) that runs over the word limit, so it fits on one page.
// Only trims; never adds anything. Run: node deck/one-page.mjs
import fs from "fs";
import path from "path";
import { shortenResume } from "../lib/claude.mjs";

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const LIMIT = 460;   // a little slack over the 430 target before we bother
const words = (s) => s.split(/\s+/).filter(Boolean).length;

const tf = path.join(ROOT, "data", "tracks.json");
const tracks = JSON.parse(fs.readFileSync(tf, "utf8"));
for (const [k, md] of Object.entries(tracks)) {
  if (words(md) <= LIMIT) continue;
  tracks[k] = await shortenResume(md);
  console.log(`${k} resume: ${words(md)} -> ${words(tracks[k])} words`);
}
fs.writeFileSync(tf, JSON.stringify(tracks, null, 2));

const jf = path.join(ROOT, "data", "jobs.json");
const jobs = JSON.parse(fs.readFileSync(jf, "utf8"));
for (const j of Object.values(jobs)) {
  const md = j.tailored?.resume_markdown;
  if (!md || j.tailored.resume_shared || !["ready", "scored"].includes(j.status) || words(md) <= LIMIT) continue;
  j.tailored.resume_markdown = await shortenResume(md);
  j.updatedAt = Date.now();   // so the Word file gets rebuilt
  console.log(`${j.company}: ${words(md)} -> ${words(j.tailored.resume_markdown)} words`);
}
fs.writeFileSync(jf, JSON.stringify(jobs, null, 2));
