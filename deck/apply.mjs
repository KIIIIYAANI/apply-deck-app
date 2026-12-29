// The Apply button: gets one job ready to send, reporting progress the Deck shows as a bar.
// Prints lines like "PROGRESS 40 Writing your cover letter". Only this job uses AI, nothing else.
// Run: node deck/apply.mjs <job id>
import fs from "fs";
import path from "path";
import { execFileSync } from "child_process";
import * as ai from "../lib/claude.mjs";
import { fetchQuestions } from "../lib/jobs.mjs";
import { sharedResumeFor } from "../lib/tracks.mjs";

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const FILE = path.join(ROOT, "data", "jobs.json");
const say = (pct, text) => console.log(`PROGRESS ${Math.round(pct)} ${text}`);

const id = process.argv[2];
const jobs = JSON.parse(fs.readFileSync(FILE, "utf8"));
const job = jobs[id];
if (!job) { console.error(`No job with id ${id}`); process.exit(1); }
const profile = JSON.parse(fs.readFileSync(path.join(ROOT, "data", "profile.json"), "utf8"));

say(5, "Reading the listing");
say(12, "Getting the application's questions");
// Privacy panel > "Search job boards" off: use the questions already saved, don't contact the job system.
const questions = process.env.DECK_NO_BOARDS === "1" ? job.questions || [] : await fetchQuestions(job).catch(() => job.questions || []);
say(22, questions.length ? `Found ${questions.length} questions` : "No questions published; writing the letter");

const { track, resume } = sharedResumeFor(job.title);
say(28, resume ? `Using your ${track} resume` : "Writing a resume for this kind of job");

// The AI step takes a minute or two and doesn't report its own progress, so the bar creeps toward 85% meanwhile.
let pct = 30;
const tick = setInterval(() => { pct += (85 - pct) * 0.06; say(pct, "Writing your cover letter and answers"); }, 2000);
say(30, "Writing your cover letter and answers");
let t;
try {
  t = await ai.tailor(profile, `${job.title} at ${job.company}${job.location ? ` (${job.location})` : ""}\n\n${job.listing || job.text}`, questions, { sharedResume: resume });
} finally { clearInterval(tick); }

const fresh = JSON.parse(fs.readFileSync(FILE, "utf8"));   // re-read in case something else saved meanwhile
fresh[id] = { ...fresh[id], track, questions, tailored: t, fit_score: t.fit_score, callback_score: t.callback_score, velocity: t.velocity, why: t.why, status: fresh[id].status === "applied" ? "applied" : "ready", updatedAt: Date.now() };
fs.writeFileSync(FILE, JSON.stringify(fresh, null, 2));

say(90, "Making the Word files");
execFileSync(process.execPath, [path.join(ROOT, "deck", "build-manifest.mjs")], { cwd: ROOT, stdio: "ignore" });
say(100, "Ready: open the application");
