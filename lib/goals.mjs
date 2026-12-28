// The two goals, as two scores from 0 to 99 for each job. Plain rules, no AI, so they cost nothing.
//   Quick success: how fast this job can turn into paid work (callback odds, how new the listing is, few barriers).
//   Lifestyle fit: how well it fits your life and goals (career fit, pay against your target, schedule).
const clamp = (n) => Math.max(0, Math.min(99, Math.round(n)));

/** Your pay floor and target in $/hr, read from profile.lifestyle.salary_floor ("$18/hr minimum ...; target $20–22/hr"). */
export function payTargets(profile) {
  const s = String(profile?.lifestyle?.salary_floor || "");
  // Every amount as $/hr: "$37,500/yr" and "$85k" are yearly, "$20–22/hr" is a range.
  const amounts = (t) => (t.match(/\$?\s?\d[\d,]*(\.\d+)?\s*k?/gi) || [])
    .map((x) => parseFloat(x.replace(/[$,\s]/g, "")) * (/k/i.test(x) ? 1000 : 1))
    .filter((n) => n >= 5).map((n) => (n >= 300 ? n / 2080 : n));
  const [before, after = ""] = s.split(/target/i);
  const floor = amounts(before)[0] ?? null;
  const t = amounts(after);
  return { floor, target: t.length ? Math.max(...t) : floor };
}

export function goalScores(j, { floor, target }, payHourly, now = Date.now()) {
  const text = `${j.title}\n${j.listing || j.text || ""}`;
  const callback = typeof j.callback_score === "number" ? j.callback_score : 40;
  const fit = typeof j.fit_score === "number" ? j.fit_score : 50;

  const days = j.postedAt ? (now - j.postedAt) / 86400000 : 30;
  const fresh = days < 3 ? 99 : days < 7 ? 75 : days < 14 ? 45 : 15;
  let open = 99;
  if (/\b(bachelor'?s|associate'?s) degree (is )?required\b/i.test(text)) open -= 40;
  const yrs = text.match(/\b(\d{1,2})\+?\s*(-|to)?\s*\d*\s*years?(\s+of)?\s+(relevant\s+|professional\s+)?experience/i);
  if (yrs && Number(yrs[1]) >= 3) open -= 30;
  if (/\b(certification|license) (is )?required\b/i.test(text)) open -= 20;
  const quick = clamp(0.6 * callback + 0.2 * fresh + 0.2 * open);

  let pay = 50;   // pay not listed
  if (payHourly != null && floor != null) {
    if (payHourly < floor) pay = 10;
    else if (payHourly >= (target ?? floor)) pay = 99;
    else pay = 50 + 40 * ((payHourly - floor) / Math.max(1, (target ?? floor) - floor));
  }
  let schedule = 99;
  if (/\b(overnight|night shift|graveyard)\b/i.test(text)) schedule -= 45;
  if (/\bweekends? (are )?required\b|\bmust (be able to )?work weekends\b/i.test(text)) schedule -= 30;
  if (/\b(on-?call)\b/i.test(text)) schedule -= 20;
  const life = clamp(0.45 * fit + 0.35 * pay + 0.2 * schedule);

  return { quick, life };
}
