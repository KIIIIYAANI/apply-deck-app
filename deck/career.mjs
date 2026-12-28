// Career path backend. stdin: {job:{jobId,title,company,text}, taken:[{title,company,start,end,learned}], ai:true|false}
// Prints one JSON line. Without AI it still shows the skills in the listing and saved jobs that use them.
import fs from "fs";
import path from "path";
import { jobPay, listingsLike, skillsIn } from "../lib/market.mjs";

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const read = (f) => { try { return JSON.parse(fs.readFileSync(path.join(ROOT, "data", f), "utf8")); } catch { return {}; } };
const input = JSON.parse(fs.readFileSync(0, "utf8"));
const jobs = read("jobs.json"), profile = read("profile.json");
const saved = jobs[input.job.jobId] || {};
const job = { title: input.job.title, company: input.job.company || "", text: saved.listing || saved.text || input.job.text || "" };
const norm = (s) => String(s || "").toLowerCase().replace(/[^a-z0-9+#]+/g, " ").trim();

// "None yet (no Zendesk)" in a profile means the person does NOT have it.
const positive = JSON.stringify([profile.skills, profile.experience, profile.tool_experience, profile.education, profile.projects]).replace(/\b(no|not|none|never|without)\b[^.;)"]*/gi, " ");
const facts = ` ${norm(positive)} `;
const learned = new Set((input.taken || []).flatMap((t) => t.learned || []).map(norm));
const has = (s) => learned.has(norm(s)) || facts.includes(` ${norm(s)} `);

function local() {
  const skills = skillsIn(`${job.title}\n${job.text}`);
  const pay = jobPay({ ...saved, text: job.text });
  // Saved jobs that use the same skills (two or more, when the listing names that many) and pay more.
  const next = Object.values(jobs).filter((j) => j.id !== input.job.jobId)
    .map((j) => ({ j, pay: jobPay(j), same: skillsIn(`${j.title}\n${j.listing || j.text}`).filter((s) => skills.includes(s)) }))
    .filter((x) => x.same.length >= Math.max(1, Math.min(2, skills.length)) && x.pay != null && x.pay > (pay ?? 0)).sort((a, b) => b.same.length - a.same.length || b.pay - a.pay).slice(0, 5)
    .map((x) => ({ title: x.j.title, company: x.j.company, url: x.j.url || x.j.applyUrl || "", pay: x.pay, same: x.same }));
  return { ai: false, skills_here: skills.map((s) => ({ skill: s, how: "Named in the listing", stated: true, have: has(s) })), branches: [], first_steps: [], next };
}

try {
  if (!input.ai) { console.log(JSON.stringify(local())); process.exit(0); }
  const { careerPath } = await import("../lib/claude.mjs");
  const p = await careerPath(profile, job, input.taken || []);
  // Check the AI's work against your own facts: "have" and "here" must be true.
  const here = new Set(p.skills_here.map((s) => norm(s.skill)));
  const skills_here = p.skills_here.slice(0, 8).map((s) => ({ ...s, stated: s.stated && !!job.text, have: has(s.skill) }));
  const branches = p.branches.slice(0, 3).map((b) => ({ ...b, stages: b.stages.slice(0, 3).map((s) => ({
    ...s, pay_low: Math.round(Math.min(s.pay_low, s.pay_high)), pay_high: Math.round(Math.max(s.pay_low, s.pay_high)),
    needs: s.needs.slice(0, 6).map((n) => ({ skill: n.skill, status: has(n.skill) ? "have" : here.has(norm(n.skill)) ? "here" : n.status === "here" ? "later" : n.status })),
    saved: listingsLike(jobs, s.title) })) }));
  console.log(JSON.stringify({ ai: true, skills_here, branches, first_steps: p.first_steps.slice(0, 3), next: [] }));
} catch (e) { console.log(JSON.stringify({ error: e.message })); }
