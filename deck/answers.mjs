// Answers tab: drafts answers for an application you fill in by hand.
// Reads {"questions","materials","resume","letter","job","length","redo":{"question","answer","change"},"jobId","explain"} on stdin.
// Prints "PROGRESS <pct> <step>" lines, then "RESULT {json}" or "ERROR other <message>".
import fs from "fs";
import path from "path";
import * as ai from "../lib/claude.mjs";

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const say = (pct, text) => console.log(`PROGRESS ${Math.round(pct)} ${text}`);
const fail = (msg) => { console.log(`ERROR other ${String(msg).replace(/\s+/g, " ")}`); process.exit(0); };
const str = (x) => String(x || "").trim();

const input = JSON.parse(fs.readFileSync(0, "utf8"));
let profile;
try { profile = JSON.parse(fs.readFileSync(path.join(ROOT, "data", "profile.json"), "utf8")); } catch { fail("There is no profile yet. Open Set up first (the person button at the top)."); }

const MAX = { questions: 8000, materials: 20000, resume: 8000, letter: 5000 };
const got = {}, notes = [];
for (const k of Object.keys(MAX)) got[k] = str(input[k]).slice(0, MAX[k]);
if (str(input.questions).length > MAX.questions) fail("That is too much text for one go. Paste fewer questions at a time.");
if (str(input.materials).length > MAX.materials) notes.push("Your materials were long, so only the first part was used.");
// A question card sends the job's id: use the saved listing too.
let listing = "";
if (input.jobId) try { const j = JSON.parse(fs.readFileSync(path.join(ROOT, "data", "jobs.json"), "utf8"))[input.jobId]; listing = str(j?.listing || j?.text).slice(0, 6000); } catch {}
const redo = input.redo || null;
if (!redo && got.questions.length < 4) fail("Paste at least one question first.");

// Safety net after the AI: numbers must come from your own material, limits must hold, and personal or legal questions get a reminder.
const nums = (x) => str(x).replace(/(\d),(?=\d{3})/g, "$1").match(/\d+(\.\d+)?/g) || [];
const known = new Set(nums([JSON.stringify(profile), got.materials, listing, got.resume, got.letter, redo && `${redo.answer} ${redo.change}`].join(" ")));
const PERSONAL = /\b(gender|pronouns?|race|ethnicity|veteran|sexual orientation|transgender|sponsorship|visa|legally authori[sz]ed|work authori[sz]ation|convicted|felony|criminal|date of birth|social security|do you have a disability)\b/i;
function check(a) {
  const w = [], t = a.answer.trim();
  const words = t ? t.split(/\s+/).length : 0;
  const odd = nums(t).filter((n) => !known.has(n));
  if (odd.length) w.push(`Check this number, it is not in your material: ${[...new Set(odd)].join(", ")}.`);
  if (a.limit_words > 0 && words > a.limit_words) w.push(`Too long: ${words} words, the limit is ${a.limit_words}.`);
  if (a.limit_characters > 0 && t.length > a.limit_characters) w.push(`Too long: ${t.length} characters, the limit is ${a.limit_characters}.`);
  if (t && PERSONAL.test(a.question)) w.push("This is a personal or legal question. Check the answer yourself.");
  return { question: a.question.trim(), answer: t, needsYou: a.needs_you || !t, note: a.note.trim(), warn: w, limitWords: Math.max(0, a.limit_words), limitCharacters: Math.max(0, a.limit_characters), meaning: str(a.meaning) };
}

const doing = redo ? "Rewriting this answer" : "Drafting your answers";
let pct = 10;
say(pct, doing);
const tick = setInterval(() => { pct += (92 - pct) * 0.06; say(pct, doing); }, 2000);
try {
  const r = await ai.draftAnswers(profile, { ...got, listing, explain: !!input.explain, job: str(input.job).slice(0, 300), length: input.length, redo });
  clearInterval(tick);
  if (!r.answers.length) fail("No question was found in that text. Paste the question as it is written on the form.");
  console.log(`RESULT ${JSON.stringify({ answers: r.answers.map(check), notes })}`);
} catch (e) { clearInterval(tick); fail(e.message); }
