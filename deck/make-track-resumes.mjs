// Writes one reusable resume per kind of job (no company named), saved in data/tracks.json.
// New jobs of the same kind can use these, so only a fresh cover letter is needed.
// Run: node deck/make-track-resumes.mjs ["Customer support" ...]
import fs from "fs";
import path from "path";
import * as ai from "../lib/claude.mjs";

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const file = path.join(ROOT, "data", "tracks.json");
const profile = JSON.parse(fs.readFileSync(path.join(ROOT, "data", "profile.json"), "utf8"));
const TRACKS = {
  "Customer support": "Remote customer support / customer service representative roles (email, chat and phone). Full-time, entry level, US. Typical duties: answer customer questions, solve account and billing issues, document interactions, escalate when needed, follow service standards. Typical tools: help desk or CRM software, Microsoft Office.",
  "Admin & operations": "Remote administrative and operations roles: receptionist, coordinator, case administrator, people operations coordinator. Full-time, entry level, US. Typical duties: scheduling, correspondence, onboarding support, keeping records accurate, coordinating between teams. Typical tools: Microsoft Office, calendars, web-based systems.",
  "Technical support": "Remote product or technical support roles at software companies. Full-time, entry level, US. Typical duties: troubleshoot user issues, write clear help replies, test and report bugs, give product feedback, learn the product deeply.",
};
const only = process.argv.slice(2);
const out = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, "utf8")) : {};
for (const [track, desc] of Object.entries(TRACKS)) {
  if (only.length && !only.includes(track)) continue;
  const listing = `${track} roles (general resume for this kind of job; do NOT name any company and do NOT mention a specific employer's product)\n\n${desc}`;
  const t = await ai.tailor(profile, listing, []);
  out[track] = t.resume_markdown;
  fs.writeFileSync(file, JSON.stringify(out, null, 2));
  console.log("saved", track);
}
