// "Find more jobs" in the Apply Deck: searches the boards in data/sweep.json and scores new matches.
// Run: node deck/sweep.mjs
import { runSweep, loadSettings } from "../lib/sweep.mjs";
const settings = await loadSettings();
const r = await runSweep(settings, { onProgress: (m) => console.log(m) });
console.log(`Found ${r.totalOpen} open roles on ${r.boardsChecked} searches · ${r.scored.length} new matches added.`);
if (r.errors.length) console.log(`Some boards didn't answer: ${r.errors.map((e) => e.split(":")[0] + ":" + e.split(":")[1]).join(", ")}`);
