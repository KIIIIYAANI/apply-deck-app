// Set up backend.
//   node deck/setup.mjs resume < text   -> {headline, experience, skills, education} read from a resume (uses your AI)
//   node deck/setup.mjs search < json   -> writes data/sweep.json from {targets:[job titles], level}, so "Find more jobs" looks for your kind of work
import fs from "fs";
import path from "path";
import { creativeOf, CREATIVE_SEARCH } from "../lib/creative.mjs";

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const out = (x) => console.log(JSON.stringify(x));
const input = fs.readFileSync(0, "utf8");
try {
  if (process.argv[2] === "resume") {
    const { readResume } = await import("../lib/claude.mjs");
    out(await readResume(input));
  } else {
    const { targets = [], level = "" } = JSON.parse(input);
    const names = targets.map((t) => String(t).trim().toLowerCase()).filter(Boolean).slice(0, 8);
    const file = path.join(ROOT, "data", "sweep.json");
    if (!names.length) { out({ ok: true }); process.exit(0); }
    const FILLER = /^(and|for|the|with|entry|level|junior|senior|lead|remote|part|full|time|job|jobs|work|any)$/;
    const keywords = [...new Set(names.flatMap((n) => n.split(/[^a-z0-9+#]+/)).filter((w) => w.length > 1 && !FILLER.test(w)))];
    const HIGH = ["senior", "sr.", "sr ", "manager", "director", "head of", "vp", "principal", "staff ", "lead"];
    const skip = { "Entry level": HIGH, "Some experience": ["director", "head of", "vp", "principal"], "Experienced": ["intern", "junior", "entry level"], "Leading people": ["intern", "junior", "entry level"] }[level] || [];
    let old = {}; try { old = JSON.parse(fs.readFileSync(file, "utf8")); } catch {}
    const settings = { ...old, sources: names.map((n) => `himalayas:${n}`), keywords, exclude: skip.filter((w) => !names.some((n) => n.includes(w.trim()))),
      locations: [], maxScored: old.maxScored ?? 40, maxAgeDays: old.maxAgeDays ?? 21, creative: { ...CREATIVE_SEARCH, on: false } };
    fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
    fs.writeFileSync(file, JSON.stringify(settings, null, 2), { mode: 0o600 });
    out({ ok: true, creative: names.some((n) => creativeOf({ title: n })) });
  }
} catch (e) { out({ error: e.message }); }
