// Coach tab backend.
//   node deck/coach.mjs market        -> prints skill demand from the saved listings (JSON)
//   node deck/coach.mjs ask < history -> history is JSON [{role:"user"|"coach", text}]; prints {reply, follow_ups}
import fs from "fs";
import path from "path";
import { marketStats } from "../lib/market.mjs";

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const read = (f) => { try { return JSON.parse(fs.readFileSync(path.join(ROOT, "data", f), "utf8")); } catch { return {}; } };
const market = marketStats(read("jobs.json"), read("profile.json").skills || []);

if (process.argv[2] === "market") {
  console.log(JSON.stringify(market));
} else {
  const { coach } = await import("../lib/claude.mjs");
  const history = JSON.parse(fs.readFileSync(0, "utf8"));
  try {
    console.log(JSON.stringify(await coach(read("profile.json"), market, history.slice(-12))));
  } catch (e) {
    console.log(JSON.stringify({ reply: "The coach could not answer: " + e.message, follow_ups: [] }));
  }
}
