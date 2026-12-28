// Any job tab: writes a cover letter, and a resume fitted to the job, for a job link (or listing text) you paste.
// Reads {"url","text","resume","fit"} on stdin. Prints "PROGRESS <pct> <step>" lines, then "RESULT {json}" or "ERROR <kind> <message>".
// kind "paste" = the page could not be read, so the app asks for the listing text instead.
import fs from "fs";
import path from "path";
import * as ai from "../lib/claude.mjs";
import { fetchListing } from "../lib/jobs.mjs";

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const read = (f, d) => { try { return JSON.parse(fs.readFileSync(path.join(ROOT, "data", f), "utf8")); } catch { return d; } };
const say = (pct, text) => console.log(`PROGRESS ${Math.round(pct)} ${text}`);
const fail = (kind, msg) => { console.log(`ERROR ${kind} ${String(msg).replace(/\s+/g, " ")}`); process.exit(0); };

const input = JSON.parse(fs.readFileSync(0, "utf8"));
const pasted = String(input.text || "").trim();
const link = String(input.url || "").trim();
const profile = read("profile.json", null);
if (!profile) fail("other", "There is no profile yet. Open Set up first (the person button at the top).");

let job = { company: "", title: "", location: "", text: pasted.slice(0, 15000) };
if (!pasted) {
  let u;
  try { u = new URL(/^[a-z]+:\/\//i.test(link) ? link : `https://${link}`); } catch { fail("other", "That is not a web link. Copy the full address of the job page."); }
  if (!/^https?:$/.test(u.protocol) || u.username || !u.hostname.includes(".") || /^[\d.]+$|\.local$/.test(u.hostname)) fail("other", "That is not a link to a job page.");
  // A job already in the deck: use the saved listing, no need to visit the site.
  const bare = (x) => String(x || "").split(/[?#]/)[0].replace(/\/+$/, "").toLowerCase();
  const saved = u.search ? null : Object.values(read("jobs.json", {})).find((j) => [j.url, j.applyUrl].some((x) => x && !String(x).includes("?") && bare(x) === bare(u.href)));
  if (saved) job = { ...saved, text: saved.listing || saved.text };
  else {
    // These sites do not allow apps to read their pages.
    if (/(^|\.)(linkedin|indeed|glassdoor|ziprecruiter)\.com$/.test(u.hostname)) fail("paste", `${u.hostname.replace(/^www\./, "")} does not let apps read its pages. Copy the job description there and paste it in the box above.`);
    say(10, "Reading the job page");
    try { job = await fetchListing(u.href); }
    catch { fail("paste", "This site did not let the app read the page. Copy the job description there and paste it in the box above."); }
  }
}
if (job.text.length < 150) fail("paste", "That is too short to be a job description. Paste the full text in the box above.");

// Safety net after the AI: every employer, title, year and number in the fitted resume must be in the profile or the current resume.
function factCheck(r, source) {
  const norm = (x) => String(x || "").toLowerCase().replace(/[‘’]/g, "'").replace(/[^a-z0-9']+/g, " ").trim();
  const facts = ` ${norm(source)} `, has = (x) => facts.includes(` ${norm(x)} `) , warn = [];
  const nums = (x) => String(x || "").replace(/(\d),(?=\d{3})/g, "$1").match(/\d+(\.\d+)?/g) || [];
  const experience = r.experience.filter((e) => {
    // "Employer, City, ST" and "Employer (City)" both count when the employer's own name is known.
    const ok = !e.employer || has(e.employer) || has(e.employer.split(/[,(|]/)[0]);
    if (!ok) warn.push(`Removed "${e.title}, ${e.employer}" from the resume: it is not in your profile.`);
    return ok;
  });
  for (const e of experience) {
    if (!has(e.title)) warn.push(`Check the job title "${e.title}": it is not worded this way in your profile.`);
    if (nums(e.dates).some((n) => !has(n))) warn.push(`Check the dates for "${e.title}": ${e.dates}.`);
  }
  for (const line of [r.summary, ...r.skills, ...experience.flatMap((e) => e.bullets), ...r.education])
    if (nums(line).some((n) => !has(n))) warn.push(`Check this number, it is not in your profile: "${line}"`);
  // A skill needs its main words in the sources too (compared by word start, so "training" matches "trained").
  // "None yet (no Zendesk, CRM)" in the profile means the candidate does NOT have it, so those parts don't count.
  const positive = String(source).replace(/\b(no|not|none|never|without)\b[^.;)"]*/gi, " ");
  const stems = new Set(norm(positive).split(" ").map((w) => w.slice(0, 5)));
  const known = (k) => norm(k).split(" ").filter((w) => w.length > 4).every((w) => stems.has(w.slice(0, 5)));
  const skills = r.skills.filter(known), cut = r.skills.filter((k) => !known(k));
  if (cut.length) warn.push(`Left out of your skills, because your profile does not show them: ${cut.join(", ")}. Add them back only if they are true.`);
  return { resume: { ...r, skills, experience }, warn };
}
// Simple text the app shows for editing and turns into the PDF.
const one = (x) => String(x || "").replace(/\s+/g, " ").trim();
function toText(r) {
  const out = ["## Summary", one(r.summary), "", "## Skills", ...r.skills.map((s) => `- ${one(s)}`), "", "## Experience"];
  for (const e of r.experience) out.push(`### ${[e.title, e.employer, e.dates].map((x) => one(x).replace(/\|/g, "/")).join(" | ")}`, ...e.bullets.map((b) => `- ${one(b)}`), "");
  if (r.education.length) out.push("## Education", ...r.education.map((x) => `- ${one(x)}`));
  return out.join("\n").trim();
}

const doing = input.fit ? "Fitting your resume and writing your letter" : "Writing your cover letter";
let pct = 30;
say(pct, doing);
const tick = setInterval(() => { pct += (92 - pct) * (input.fit ? 0.04 : 0.07); say(pct, doing); }, 2000);
try {
  const head = [job.title, job.company && `at ${job.company}`, job.location && `(${job.location})`].filter(Boolean).join(" ");
  const r = await ai.coverLetter(profile, `${head}\n\n${job.text}`, String(input.resume || "").slice(0, 8000), { fitResume: !!input.fit });
  clearInterval(tick);
  if (!r.is_job || !r.cover_letter) fail("paste", "That page does not show one job. Copy the job description and paste it in the box above.");
  const fitted = r.resume ? factCheck(r.resume, `${JSON.stringify(profile)} ${input.resume || ""}`) : null;
  console.log(`RESULT ${JSON.stringify({ company: r.company || job.company || "", title: r.job_title || job.title || "", letter: r.cover_letter,
    check: [...(fitted?.warn || []), ...r.check_first.slice(0, 3)], resume: fitted ? toText(fitted.resume) : "", changes: (r.resume_changes || []).slice(0, 3) })}`);
} catch (e) { clearInterval(tick); fail("other", e.message); }
