// Fetch job listings from public job-board feeds (Greenhouse, Lever, Ashby, Workable, SmartRecruiters,
// Recruitee) and remote-job boards (Himalayas, Remotive, Jobicy, RemoteOK),
// or fall back to reading the page text. No scraping of LinkedIn/Indeed.

const UA = { "User-Agent": "resume_gen/0.1 (personal job search tool)" };

async function getJSON(url) {
  const r = await fetch(url, { headers: UA, signal: AbortSignal.timeout(40000) });
  if (!r.ok) throw new Error(`${new URL(url).host} returned ${r.status}`);
  return r.json();
}

export function htmlToText(html = "") {
  return html
    .replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, "&")
    .replace(/<(script|style|noscript)[\s\S]*?<\/\1>/gi, " ")
    .replace(/<\/(p|div|li|h[1-6]|br|tr)>/gi, "\n")
    .replace(/<li[^>]*>/gi, "• ")
    .replace(/<[^>]+>/g, " ")
    .replace(/&nbsp;/g, " ")
    .replace(/[ \t]+/g, " ")
    .replace(/^\s*•?\s*$/gm, "")
    .replace(/\n\s*\n+/g, "\n\n")
    .trim();
}

function normGreenhouse(board, j) {
  return {
    id: `gh-${board}-${j.id}`,
    platform: "greenhouse",
    company: board,
    title: j.title,
    location: j.location?.name || "",
    url: j.absolute_url,
    applyUrl: j.absolute_url,
    postedAt: Date.parse(j.first_published || j.updated_at || "") || null,
    text: htmlToText(j.content || ""),
  };
}

function normLever(site, j) {
  const lists = (j.lists || []).map((l) => `${l.text}\n${htmlToText(l.content)}`).join("\n\n");
  return {
    id: `lv-${site}-${j.id}`,
    platform: "lever",
    company: site,
    title: j.text,
    location: j.categories?.location || "",
    url: j.hostedUrl,
    applyUrl: j.applyUrl || j.hostedUrl,
    postedAt: j.createdAt || null,
    text: [j.descriptionPlain, lists, j.additionalPlain].filter(Boolean).join("\n\n"),
  };
}

function normAshby(org, j) {
  return {
    id: `ab-${org}-${j.id}`,
    platform: "ashby",
    company: org,
    title: j.title.trim(),
    location: j.location || (j.isRemote ? "Remote" : ""),
    url: j.jobUrl,
    applyUrl: j.applyUrl || j.jobUrl,
    postedAt: Date.parse(j.publishedAt || "") || null,
    text: j.descriptionPlain || htmlToText(j.descriptionHtml || ""),
  };
}

// Many job pages carry the listing as structured data (schema.org JobPosting), even when the page itself needs JavaScript.
function jobPosting(html) {
  for (const m of html.matchAll(/<script[^>]*application\/ld\+json[^>]*>([\s\S]*?)<\/script>/gi)) {
    let d; try { d = JSON.parse(m[1]); } catch { continue; }
    const j = [d, ...(Array.isArray(d) ? d : []), ...(d?.["@graph"] || [])].find((x) => [x?.["@type"]].flat().includes("JobPosting"));
    if (!j) continue;
    const place = [j.jobLocation].flat().map((l) => [l?.address?.addressLocality, l?.address?.addressRegion].filter(Boolean).join(", ")).filter(Boolean).join("; ");
    return {
      company: typeof j.hiringOrganization === "string" ? j.hiringOrganization : j.hiringOrganization?.name || "",
      title: htmlToText(htmlToText(String(j.title || ""))).replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(+n)), location: place || (j.jobLocationType === "TELECOMMUTE" ? "Remote" : ""),
      postedAt: Date.parse(j.datePosted || "") || null, text: htmlToText(htmlToText(String(j.description || ""))).slice(0, 15000),
    };
  }
  return null;
}

// ---- Single listing from a pasted URL ----
export async function fetchListing(rawUrl) {
  const url = new URL(rawUrl);
  const parts = url.pathname.split("/").filter(Boolean);

  if (/greenhouse\.io$/.test(url.hostname)) {
    const ghId = url.searchParams.get("gh_jid") || url.searchParams.get("token") || parts[parts.indexOf("jobs") + 1];
    const board = url.searchParams.get("for") || parts[0];
    if (board && ghId) return normGreenhouse(board, await getJSON(`https://boards-api.greenhouse.io/v1/boards/${board}/jobs/${ghId}`));
  }
  if (url.hostname === "jobs.lever.co" && parts.length >= 2) {
    return normLever(parts[0], await getJSON(`https://api.lever.co/v0/postings/${parts[0]}/${parts[1]}`));
  }
  if (url.hostname === "jobs.ashbyhq.com" && parts.length >= 2) {
    const board = await getJSON(`https://api.ashbyhq.com/posting-api/job-board/${parts[0]}`);
    const j = (board.jobs || []).find((x) => x.id === parts[1]);
    if (j) return normAshby(parts[0], j);
  }

  // Generic page: read visible text. Many sites block this; the UI offers paste-in as a fallback.
  const r = await fetch(rawUrl, { headers: UA, redirect: "follow", signal: AbortSignal.timeout(30000) });
  if (!r.ok) throw new Error(`That page returned ${r.status}. Paste the listing text instead.`);
  const html = await r.text();
  const posting = jobPosting(html);
  if (posting && posting.text.length >= 200) return { id: `url-${Date.now()}`, platform: "web", url: rawUrl, applyUrl: rawUrl, ...posting };
  const title = (html.match(/<title[^>]*>([\s\S]*?)<\/title>/i)?.[1] || "Job listing").trim();
  const text = htmlToText(html).slice(0, 15000);
  if (text.length < 400) throw new Error("Couldn't read that page (it may need a login or JavaScript). Paste the listing text instead.");
  return { id: `url-${Date.now()}`, platform: "web", company: url.hostname.replace(/^www\./, ""), title, location: "", url: rawUrl, applyUrl: rawUrl, text };
}

// ---- Sweep: all open roles on a company board, or a search on a remote-jobs board ----
// Company boards:   greenhouse:slug  lever:slug  ashby:slug  workable:slug  smartrecruiters:slug  recruitee:slug
// Remote job boards (many companies at once, US-eligible only):
//   himalayas:customer support   (any search words; reads up to 3 pages)
//   remotive:customer-service    (a Remotive category)
//   jobicy:supporting            (a Jobicy industry)
//   remoteok:support             (a RemoteOK tag)
export const DEFAULT_SOURCES = [
  // A wide start, until Set up knows which jobs you want.
  "himalayas:customer support", "himalayas:administrative assistant", "himalayas:marketing", "himalayas:designer",
  "himalayas:software", "himalayas:sales", "himalayas:accounting", "himalayas:teacher", "himalayas:healthcare", "himalayas:project manager",
];

const toMs = (v) => (typeof v === "number" ? (v < 1e12 ? v * 1000 : v) : Date.parse(v || "") || null);
// Pay as "lo-hi" in dollars (hourly stays hourly, monthly becomes yearly) so the Deck can read and sort it.
function payRange(lo, hi, period = "") {
  lo = Number(lo) || 0; hi = Number(hi) || lo;
  if (!lo && !hi) return "";
  if (/month/i.test(period)) { lo *= 12; hi *= 12; }
  if (/week/i.test(period)) { lo *= 52; hi *= 52; }
  return lo === hi ? String(lo) : `${lo}-${hi}`;
}
// Remote boards often list worldwide or Europe-only jobs: keep only ones a US-based person can take.
const US_OK = /\b(us|usa|u\.s\.|united states|america|americas|north america|anywhere|worldwide|global|remote)\b/i;
const usOK = (loc) => !loc || US_OK.test(loc);

export async function fetchBoard(source) {
  const i = source.indexOf(":");
  const platform = source.slice(0, i).trim().toLowerCase(), slug = source.slice(i + 1).trim();
  if (platform === "greenhouse") {
    const d = await getJSON(`https://boards-api.greenhouse.io/v1/boards/${slug}/jobs?content=true`);
    return (d.jobs || []).map((j) => normGreenhouse(slug, j));
  }
  if (platform === "lever") {
    const d = await getJSON(`https://api.lever.co/v0/postings/${slug}?mode=json`);
    return d.map((j) => normLever(slug, j));
  }
  if (platform === "ashby") {
    const d = await getJSON(`https://api.ashbyhq.com/posting-api/job-board/${slug}`);
    return (d.jobs || []).map((j) => normAshby(slug, j));
  }
  if (platform === "workable") {
    const d = await getJSON(`https://apply.workable.com/api/v1/widget/accounts/${slug}?details=true`);
    return (d.jobs || []).map((j) => ({
      id: `wk-${slug}-${j.shortcode}`, platform: "workable", company: d.name || slug, title: j.title,
      location: [j.city, j.state, j.country].filter(Boolean).join(", ") || (j.telecommuting ? "Remote" : ""),
      url: j.url || j.shortlink, applyUrl: j.application_url || j.url, postedAt: toMs(j.published_on || j.created_at),
      text: htmlToText(j.description || ""),
    }));
  }
  if (platform === "smartrecruiters") {
    const d = await getJSON(`https://api.smartrecruiters.com/v1/companies/${slug}/postings?limit=100`);
    return (d.content || []).map((j) => ({
      id: `sr-${slug}-${j.id}`, platform: "smartrecruiters", company: j.company?.name || slug, title: j.name,
      location: j.location?.remote ? "Remote" : [j.location?.city, j.location?.region, j.location?.country].filter(Boolean).join(", "),
      url: `https://jobs.smartrecruiters.com/${slug}/${j.id}`, applyUrl: `https://jobs.smartrecruiters.com/${slug}/${j.id}`,
      postedAt: toMs(j.releasedDate), industry: j.industry?.label || "", text: "",
    }));
  }
  if (platform === "recruitee") {
    const d = await getJSON(`https://${slug}.recruitee.com/api/offers/`);
    return (d.offers || []).map((j) => ({
      id: `rc-${slug}-${j.id}`, platform: "recruitee", company: j.company_name || slug, title: j.title || j.position,
      location: j.remote ? "Remote" : [j.city, j.country].filter(Boolean).join(", "),
      url: j.careers_url, applyUrl: j.careers_apply_url || j.careers_url, postedAt: toMs(j.published_at || j.created_at),
      text: htmlToText([j.description, j.requirements].filter(Boolean).join("\n")),
    }));
  }
  if (platform === "himalayas") {
    const out = [];
    for (let page = 1; page <= 3; page++) {
      const d = await getJSON(`https://himalayas.app/jobs/api/search?q=${encodeURIComponent(slug)}&country=US&limit=20&page=${page}`);
      for (const j of d.jobs || []) {
        const link = (j.applicationLink || j.guid || "").replace(/\?utm_source=api$/, "");
        out.push({
          id: "hm-" + link.split("/").slice(-3).filter((x) => x !== "jobs").join("-").slice(0, 60), platform: "himalayas",
          company: j.companyName, title: j.title, location: (j.locationRestrictions || []).join(", ") || "Remote (US)",
          url: link, applyUrl: link, postedAt: toMs(j.pubDate), postedSource: "himalayas",
          pay: payRange(j.minSalary, j.maxSalary, j.salaryPeriod), industry: (j.parentCategories || j.categories || [])[0] || "",
          text: htmlToText(j.description || j.excerpt || ""),
        });
      }
      if ((d.jobs || []).length < 20) break;
    }
    return out;
  }
  if (platform === "remotive") {
    const d = await getJSON(`https://remotive.com/api/remote-jobs?category=${encodeURIComponent(slug)}&limit=150`);
    return (d.jobs || []).filter((j) => usOK(j.candidate_required_location)).map((j) => ({
      id: `rm-${j.id}`, platform: "remotive", company: j.company_name, title: j.title,
      location: j.candidate_required_location || "Remote", url: j.url, applyUrl: j.url, postedAt: toMs(j.publication_date),
      pay: j.salary || "", industry: j.category || "", text: htmlToText(j.description || ""),
    }));
  }
  if (platform === "jobicy") {
    const d = await getJSON(`https://jobicy.com/api/v2/remote-jobs?count=50&geo=usa&industry=${encodeURIComponent(slug)}`);
    return (d.jobs || []).map((j) => ({
      id: `jc-${j.id}`, platform: "jobicy", company: j.companyName, title: htmlToText(j.jobTitle), location: j.jobGeo || "USA",
      url: j.url, applyUrl: j.url, postedAt: toMs(j.pubDate),
      pay: payRange(j.salaryMin, j.salaryMax, j.salaryPeriod), industry: [].concat(j.jobIndustry || [])[0] || "",
      text: htmlToText(j.jobDescription || j.jobExcerpt || ""),
    }));
  }
  if (platform === "remoteok") {
    const d = await getJSON(`https://remoteok.com/api?tag=${encodeURIComponent(slug)}`);
    return (Array.isArray(d) ? d : []).filter((j) => j.position && usOK(j.location)).map((j) => ({
      id: `ro-${j.id}`, platform: "remoteok", company: j.company, title: j.position, location: j.location || "Remote",
      url: j.url, applyUrl: j.apply_url || j.url, postedAt: toMs(j.epoch || j.date),
      pay: payRange(j.salary_min, j.salary_max, "year"), industry: "", text: htmlToText(j.description || ""),
    }));
  }
  throw new Error(`Unknown source "${source}".`);
}

// Rough industry from the company, title and listing, for sorting in the Deck. The board's own category wins when it has one.
const INDUSTRIES = [
  ["Healthcare", /\b(healthcare|health care|medical|clinic(al)?|patients?|pharma\w*|hospitals?|telehealth|telemedicine|prescriptions?|providers?)\b/g],
  ["Finance & fintech", /\b(bank(ing)?|fintech|financial|payments?|crypto\w*|lending|loans?|accounting|investing|investments?|wealth|mortgages?|brokerage|trading|coinbase|stripe|paypal|robinhood|blockchain)\b/g],
  ["Staffing & careers", /\b(staffing|recruiting firm|recruitment agency|job seekers?|career services|career coaching|placements?)\b/g],
  ["Legal", /\b(legal|law firms?|arbitration|mediation|paralegal|attorneys?|courts?|dispute resolution)\b/g],
  ["Education", /\b(education(al)?|schools?|tutor(ing)?|students?|edtech|universit(y|ies)|curriculum)\b/g],
  ["Retail & e-commerce", /\b(e-?commerce|retail|shoppers?|online store|marketplace|merchants?)\b/g],
  ["Travel & hospitality", /\b(travel(ers)?|hotels?|hospitality|airlines?|flights?|vacation|guests)\b/g],
  ["Logistics & utilities", /\b(logistics|shipping|freight|waste|recycling|utilit(y|ies)|energy|transportation|trucking|fleet)\b/g],
  ["Media & creative", /\b(media|entertainment|music|streaming|film|gaming|publishing|creators?)\b/g],
  ["Software & tech", /\b(software|saas|developers?|cloud|devops|api|engineering teams?|product teams?|open source|platform)\b/g],
];
// Benefits and EEO boilerplate mention health, dental, 401k etc. on every listing; leave it out.
export const BOILERPLATE = /(business )?travel (required|stipend|expenses|up to \d+%)|(health|dental|vision|medical|life) (insurance|benefits|coverage|plans?)|401\(?k\)?|equal opportunity[\s\S]{0,600}|we offer[\s\S]{0,500}|benefits?:[\s\S]{0,500}/gi;
export function industryOf(j) {
  // Boards often label the job's function ("Customer Service"), not the company's industry: guess those instead.
  const FUNCTION = /support|service|success|product|human resources|\bhr\b|operations|technical|admin|sales|marketing|all others|other/i;
  if (j.industry && !FUNCTION.test(j.industry)) return j.industry;
  const head = `${j.company} ${j.title}`.toLowerCase();
  const body = String(j.text || j.listing || "").slice(0, 4000).replace(BOILERPLATE, " ").toLowerCase();
  let best = ["Other", 0];
  for (const [name, re] of INDUSTRIES) {
    const n = (head.match(re) || []).length * 5 + (body.match(re) || []).length;
    if (n > best[1]) best = [name, n];
  }
  return best[1] >= 2 ? best[0] : "Other";
}

// Cheap keyword prefilter so we only spend Claude calls on plausible roles.
export function prefilter(jobs, { keywords = [], exclude = [], locations = [] }) {
  const has = (s, words) => words.some((w) => s.includes(w.toLowerCase()));
  return jobs.filter((j) => {
    const title = j.title.toLowerCase();
    const loc = (j.location || "").toLowerCase();
    if (exclude.length && has(title, exclude)) return false;
    if (keywords.length && !has(title, keywords)) return false;
    if (locations.length && !has(loc, locations)) return false;
    return true;
  });
}

// ---- Application questions (Greenhouse publishes them; Lever/Ashby don't) ----
// Skips the standard contact/file/link fields, which are the same on every form.
const STANDARD = /^(first name|last name|preferred (first )?name|email|phone|resume\/?cv|cover letter|linkedin|portfolio|website|github|upload anything|attach)/i;

export async function fetchQuestions(job) {
  if (job.platform !== "greenhouse") return [];
  const m = job.id.match(/^gh-(.+)-(\d+)$/);
  if (!m) return [];
  const d = await getJSON(`https://boards-api.greenhouse.io/v1/boards/${m[1]}/jobs/${m[2]}?questions=true`);
  // location_questions are just the city/latitude/longitude picker, not real questions.
  return (d.questions || [])
    .filter((q) => q.label && !STANDARD.test(q.label.trim()) && !q.fields.every((f) => f.type === "input_file"))
    .map((q) => ({
      question: htmlToText(q.label),
      required: Boolean(q.required),
      options: q.fields.flatMap((f) => (f.values || []).map((v) => v.label)),
    }));
}
