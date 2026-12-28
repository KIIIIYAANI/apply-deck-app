// What employers ask for, counted from the job listings saved on this Mac (data/jobs.json).
// No AI and no network: plain counts, so the coach can quote real numbers.
import { BOILERPLATE } from "./jobs.mjs";
export const SKILLS = [
  ["Zendesk", /\bzendesk\b/i], ["Salesforce", /\bsalesforce\b/i], ["HubSpot", /\bhubspot\b/i],
  ["Intercom", /\bintercom\b/i], ["Freshdesk", /\bfreshdesk\b/i], ["Gorgias", /\bgorgias\b/i],
  ["Jira", /\bjira\b/i], ["Any CRM", /\bcrm\b/i], ["Help center / knowledge base", /\b(knowledge base|help center|help centre)\b/i],
  ["Excel", /\bexcel\b/i], ["Google Workspace", /\b(google workspace|g suite|google sheets|google docs)\b/i],
  ["Microsoft Office", /\b(microsoft office|ms office|office 365|microsoft 365)\b/i],
  ["SQL", /\bsql\b/i], ["QuickBooks", /\bquickbooks\b/i], ["Shopify", /\bshopify\b/i],
  ["Slack", /\bslack\b/i], ["Notion", /\bnotion\b/i], ["Canva", /\bcanva\b/i],
  ["Phone support", /\b(phone support|inbound calls?|outbound calls?|call center|call centre)\b/i],
  ["Chat / email support", /\b(live chat|chat support|email support)\b/i],
  ["Scheduling / calendars", /\b(scheduling|calendar management|appointments?)\b/i],
  ["Data entry", /\bdata entry\b/i], ["Typing speed", /\b\d{2,3}\s*wpm\b|\btyping speed\b/i],
  ["Bilingual / Spanish", /\b(bilingual|spanish)\b/i],
  ["Technical troubleshooting", /\btroubleshoot/i], ["SaaS", /\bsaas\b/i],
  ["AI tools", /\b(ai tools?|chatgpt|generative ai|llms?)\b/i],
  ["Social media", /\bsocial media\b/i], ["Project management", /\bproject management\b/i],
  ["Healthcare / medical", /\b(hipaa|patients?|healthcare|clinical|medical (office|billing|records|practice))\b/i],
  ["Insurance", /\b(insurance (claims|agency|carrier|policies|policy|license)|claims (processing|adjust)|underwrit)/i], ["Billing / payments", /\b(billing|payments?|invoic)/i],
  ["Front desk / reception", /\b(front desk|receptionist|reception)\b/i],
  ["Degree asked for", /\b(bachelor'?s|associate'?s) degree\b/i],
  ["Weekend / evening shifts", /\b(weekends?|evenings?|overnight|night shift)\b/i],
];

export function hourly(p = "") {
  const nums = String(p).replace(/,/g, "").match(/\d+(\.\d+)?\s*k?/gi);
  if (!nums) return null;
  const vals = nums.map((n) => parseFloat(n) * (/k/i.test(n) ? 1000 : 1)).filter((n) => n >= 7);
  if (!vals.length) return null;
  const hi = Math.max(...vals);
  if (/month|mo\b/i.test(p) && hi > 300) return Math.round((hi * 12 / 2080) * 10) / 10;
  return hi >= 300 ? Math.round((hi / 2080) * 10) / 10 : hi;
}

const avg = (a) => (a.length ? Math.round((a.reduce((s, x) => s + x, 0) / a.length) * 10) / 10 : null);
const PAY_IN_TEXT = /\$\s?\d[\d,.]*\s*k?(\s*(-|–|to)\s*\$?\s?\d[\d,.]*\s*k?)?\s*(\/|per)?\s*(hour|hr|year|yr|annually|month)?/i;

export const jobPay = (j) => {
  const h = hourly(j.pay || (`${j.listing || j.text}`.match(PAY_IN_TEXT) || [""])[0]);
  return h != null && h >= 8 && h <= 150 ? h : null;
};
/** The known skills a listing asks for. No AI. */
export const skillsIn = (text) => SKILLS.filter(([name, re]) => !/^(Degree|Weekend)/.test(name) && re.test(String(text || "").replace(BOILERPLATE, " "))).map(([name]) => name);

/** Your saved listings with this kind of job title: how many, their average top pay, and up to 3 examples. */
export function listingsLike(jobs, title) {
  const words = String(title).toLowerCase().split(/[^a-z0-9]+/).filter((w) => w.length > 2 && !/^(the|and|for|with|level)$/.test(w));
  if (!words.length) return { count: 0, avgPay: null, payCount: 0, examples: [] };
  const hits = Object.values(jobs).filter((j) => { const t = ` ${String(j.title).toLowerCase().replace(/[^a-z0-9]+/g, " ")} `; return words.every((w) => t.includes(` ${w}`)); });
  const pays = hits.map(jobPay).filter((x) => x != null);
  return { count: hits.length, avgPay: avg(pays), payCount: pays.length,
    examples: hits.sort((a, b) => (b.postedAt || 0) - (a.postedAt || 0)).slice(0, 3).map((j) => ({ title: j.title, company: j.company, url: j.url || j.applyUrl || "" })) };
}

/** For each skill: how many listings ask for it, their average top pay ($/hr) and the user's average callback odds there. */
export function marketStats(jobs, mySkills = []) {
  const list = Object.values(jobs).filter((j) => j.listing || j.text);
  const pay = jobPay;
  const allPay = list.map(pay).filter((x) => x != null);
  // Your own skills count too, so the list fits every kind of work.
  const own = mySkills.filter((s) => s.length > 2 && s.length < 40 && !SKILLS.some(([, re]) => re.test(s)))
    .map((s) => [s, new RegExp(`(^|[^a-z0-9])${s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}([^a-z0-9]|$)`, "i")]);
  const rows = [...SKILLS, ...own].map(([name, re]) => {
    const hits = list.filter((j) => re.test(`${j.title}\n${String(j.listing || j.text).replace(BOILERPLATE, " ")}`));
    return {
      skill: name,
      listings: hits.length,
      share: list.length ? Math.round((hits.length / list.length) * 100) : 0,
      avgPay: avg(hits.map(pay).filter((x) => x != null)),
      avgCallback: avg(hits.map((j) => j.callback_score).filter((x) => typeof x === "number")),
    };
  }).filter((r) => r.listings > 0).sort((a, b) => b.listings - a.listings);
  return { total: list.length, avgPay: avg(allPay), rows };
}
