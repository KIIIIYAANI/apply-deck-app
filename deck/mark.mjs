// Sets a job's status from the Apply Deck. Run: node deck/mark.mjs <jobId> <applied|ready|skipped>
import fs from "fs";
import path from "path";

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const file = path.join(ROOT, "data", "jobs.json");
const [id, status] = process.argv.slice(2);
if (!id || !["applied", "ready", "skipped"].includes(status)) { console.error("usage: mark.mjs <jobId> <applied|ready|skipped>"); process.exit(1); }
const jobs = JSON.parse(fs.readFileSync(file, "utf8"));
if (!jobs[id]) { console.error("no such job " + id); process.exit(1); }
jobs[id].status = status === "ready" && !jobs[id].tailored ? "scored" : status;   // back to where it was
if (status !== "applied") delete jobs[id].appliedAt;
jobs[id].statusAt = Date.now();
if (status === "applied") jobs[id].appliedAt = Date.now();
fs.writeFileSync(file, JSON.stringify(jobs, null, 2));
console.log(`${id} -> ${status}`);
