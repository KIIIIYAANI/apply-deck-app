// The "New jobs" button in the Apply Deck: searches the boards in data/sweep.json and scores new matches.
// Run: node deck/sweep.mjs
import { runSweep, loadSettings } from "../lib/sweep.mjs";
const settings = await loadSettings();
const r = await runSweep(settings, { onProgress: (m) => console.log(m) });
const n = r.scored.length;
const down = [...new Set(r.errors.map((e) => e.split(":")[0]))];
console.log((n ? `${n} new job${n === 1 ? "" : "s"} found. Look for the "New" mark.` : "No new jobs since your last search.") + (down.length ? ` These boards did not answer: ${down.join(", ")}.` : ""));
