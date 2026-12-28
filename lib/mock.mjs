// Canned responses for demo mode (MOCK=1) so the app can be tried without an API key.
const QS = [
  ["employment history", "Let's start easy: what do you do right now, and how long have you been doing it?", "no wrong answers here"],
  ["employment history", "What's something from that job you're quietly proud of?", "numbers help, if you have them"],
  ["tasks you enjoy", "What's a task you lose track of time doing?", "this one matters a lot"],
  ["career goals", "Where would you like to be in three to five years?", "dream a little"],
  ["lifestyle and work setup", "Remote, hybrid or in person? And any places you'd love to live?", "lifestyle counts too"],
];

export function nextQuestion(transcript, focus) {
  const n = transcript.length;
  if (focus && n >= 2) return { done: true, topic: "", question: "", margin_note: "" };
  if (n >= QS.length) return { done: true, topic: "", question: "", margin_note: "" };
  const [topic, question, margin_note] = focus
    ? ["refinement", `Tell me about a time you used ${focus.split(",")[0]} for real. What happened?`, "details make it shine"]
    : QS[n];
  return { done: false, topic, question, margin_note };
}

export function profile() {
  return {
    name: "Demo Person",
    headline: "Data analyst who turns messy data into clear dashboards",
    location: "Denver, CO",
    contact: "demo@example.com",
    summary: "Analyst with 4 years of experience in operations reporting.",
    experience: [
      { title: "Data Analyst", company: "Acme Logistics", dates: "2022 to present", highlights: ["Rebuilt weekly ops reporting into a self-serve dashboard used by 40 managers", "Cut report prep time from 6 hours to 30 minutes"] },
    ],
    skills: ["SQL", "Excel", "Looker", "Python (basic)"],
    projects: [{ name: "Trail conditions tracker", description: "Side project scraping trail reports into a map" }],
    education: ["B.S. Business Analytics"],
    enjoys: ["cleaning up messy spreadsheets", "building dashboards"],
    career_goals: ["analytics engineering", "remote role"],
    industries: ["outdoor", "climate", "logistics"],
    lifestyle: { work_setup: "remote or hybrid", locations: ["Denver", "Boulder"], salary_floor: "$85k", dealbreakers: ["on-call"] },
    stories: ["Rebuilt ops reporting into a dashboard, saving 5+ hours a week"],
  };
}

export function tailored(listing, questions = []) {
  const title = (listing.split("\n")[0] || "Analyst").slice(0, 60);
  return {
    job_title: title,
    company: "Demo Company",
    resume_markdown: `# Demo Person\nDenver, CO · demo@example.com\n\n## Summary\nData analyst who turns messy operational data into self-serve dashboards. This role's focus on reporting builds directly toward a path in analytics engineering.\n\n## Experience\n**Data Analyst**, Acme Logistics (2022 to present)\n- Rebuilt weekly ops reporting into a self-serve dashboard used by 40 managers\n- Cut report prep time from 6 hours to 30 minutes using SQL and Looker\n\n## Skills\nSQL · Looker · Excel · Python (basic)\n\n## Education\nB.S. Business Analytics`,
    career_fit: "This role deepens your SQL and dashboard work and adds data-modeling exposure, the main step toward analytics engineering. It's hybrid in Denver, which matches your lifestyle goals.",
    applicant_note: "- Posts like this are usually screened for SQL depth first\n- Hiring managers want proof you've worked with non-technical stakeholders\n- Lead with the time-savings story; it's your strongest evidence\n- Expect a take-home SQL exercise",
    fit_score: 104,
    callback_score: 88,
    velocity: 95,
    why: "Strong SQL and dashboard match; no dbt experience shown.",
    gaps: ["dbt", "data modeling"],
    refine_focus: "dbt or data modeling, stakeholder management",
    cover_letter: "Dear Hiring Team,\n\nI'd like to bring my reporting work to your analytics team. Turning messy operational data into dashboards people actually use is the part of my job I enjoy most.\n\nAt Acme Logistics I rebuilt weekly ops reporting into a self-serve dashboard used by 40 managers, and cut report prep from 6 hours to 30 minutes with SQL and Looker.\n\nI'd welcome the chance to talk about how I could help your team.\n\nThank you,\nDemo Person",
    screening_answers: (questions.length ? questions : [{ question: "Why do you want to work here?" }, { question: "Will you require visa sponsorship?" }]).map((q, i) => ({
      question: q.question,
      answer: i % 2 ? "" : "Your focus on self-serve reporting matches the work I'm proudest of: a dashboard that saved managers hours every week.",
      needs_you: Boolean(i % 2),
      note: i % 2 ? "Your profile doesn't say, so answer this yourself." : "",
      from_form: questions.length > 0,
    })),
  };
}

export function careerPath(job) {
  const stage = (title, after, lo, hi, needs) => ({ title, after, pay_low: lo, pay_high: hi, needs, step: "Ask your lead for one task that uses this skill." });
  return {
    skills_here: [["Ticket tools", true], ["Customer service", true], ["Writing clearly", true], ["Problem solving", false], ["Data entry", true]].map(([skill, stated]) => ({ skill, how: `Used each day as a ${job.title}`.slice(0, 80), stated })),
    branches: [
      { name: "Specialist", why: "It uses what you already do well and pays more.", stages: [stage("Senior Support Specialist", "1 to 2 years", 24, 30, [{ skill: "Ticket tools", status: "here" }, { skill: "Customer service", status: "have" }, { skill: "Training others", status: "later" }]), stage("Support Operations Analyst", "3 to 4 years", 30, 40, [{ skill: "Excel", status: "later" }, { skill: "Data entry", status: "here" }])] },
      { name: "People lead", why: "You like helping a team.", stages: [stage("Team Lead", "2 to 3 years", 26, 34, [{ skill: "Coaching", status: "later" }, { skill: "Customer service", status: "have" }]), stage("Support Manager", "4 to 6 years", 34, 48, [{ skill: "Hiring", status: "later" }])] },
      { name: "Product", why: "You want to build things.", stages: [stage("Product Support Specialist", "1 to 2 years", 26, 34, [{ skill: "Problem solving", status: "here" }]), stage("Product Associate", "3 to 5 years", 34, 50, [{ skill: "SQL", status: "later" }])] },
    ],
    first_steps: ["Learn the ticket tool well.", "Write one help article.", "Ask to train one new person."],
  };
}

export function quickScores(jobs) {
  return jobs.map((j, i) => {
    const fit = 60 + ((j.title.length * 7 + i * 13) % 60);
    const cb = 45 + ((j.title.length * 11 + i * 5) % 70);
    return { id: j.id, fit_score: fit, callback_score: cb, velocity: Math.round(fit * 0.45 + cb * 0.55), why: "Demo score based on title keywords.", summary: "Demo summary.", keywords: ["demo"], pay: "" };
  });
}

const RQ = [
  "Thanks for making time. Walk me through your background and why this role caught your eye.",
  "Tell me about a time you had to explain data to someone non-technical. How did it go?",
  "This role uses dbt, which I don't see on your resume. How would you get up to speed?",
  "What's a project you'd point to as your best work, and why?",
];

export function rehearsal(history) {
  const n = history.length;
  const done = n >= RQ.length;
  return {
    feedback: n === 0 ? "" : done ? "Nice session. Your strongest answer was the dashboard story. Practice the dbt gap answer once more." : "Good start. Add one concrete number and finish with the result for the team.",
    answer_rating: n === 0 ? 0 : 70 + n * 8,
    next_question: done ? "" : RQ[n],
    stage: "recruiter screen",
    done,
    story_to_save: n === 2 ? "Explained a dashboard to warehouse leads, who then adopted it" : "",
  };
}
