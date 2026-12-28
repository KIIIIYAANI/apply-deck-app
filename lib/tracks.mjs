// Kinds of jobs ("tracks"). Jobs of the same kind share one resume (data/tracks.json),
// so tailoring a new job only needs a cover letter and answers. That saves a lot of AI use.
import fs from "fs";
import path from "path";

const FILE = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..", "data", "tracks.json");

export function trackOf(title = "") {
  const t = title.toLowerCase();
  if (/product support|technical|tech support|it support|help desk|solutions/.test(t)) return "Technical support";
  if (/tutor|design|writ|creative|video|content|social media|\bai\b/.test(t)) return "Creative & AI";
  if (/receptionist|administ|coordinator|operations|case |assistant|people/.test(t)) return "Admin & operations";
  if (/support|customer|service|care|success|client|representative|associate|specialist|onboarding|moderator/.test(t)) return "Customer support";
  return loadTracks()["Customer support"] ? "Customer support" : "Other";
}

export function loadTracks() {
  try { return JSON.parse(fs.readFileSync(FILE, "utf8")); } catch { return {}; }
}

/** The shared resume for this job's kind, or "" when the job needs its own (creative/AI roles always do). */
export function sharedResumeFor(title) {
  const track = trackOf(title);
  if (track === "Creative & AI") return { track, resume: "" };
  return { track, resume: loadTracks()[track] || "" };
}
