// Creative work: which creative field a job belongs to, from its title (plus a few strong words in the listing).
// Returns "" for jobs that are not creative. Used for the "Creative jobs" sort and the creative searches.

// Order matters: the first match wins, so the more specific fields come first.
export const CREATIVE_FIELDS = [
  ["AI creative", /\b(ai (artist|video|content|creative|animator|art)|generative (ai|art|video)|creative technologist|prompt (designer|artist|engineer))\b/i],
  ["DJ & live visuals", /\b(dj|disc jockey|vj|visual jockey|live visuals?|projection mapping|touchdesigner|resolume|media server)\b/i],
  ["Creative direction", /\b(creative director|art director|creative lead|head of creative|creative producer|associate creative director)\b/i],
  ["Video & film", /\b(video|videographer|film|filmmaker|cinematograph\w*|camera operator|editor \(video\)|post[- ]production|colorist|motion (graphics|designer)|animator|animation|vfx|youtube|documentary|producer \(video\))\b/i],
  ["Photography", /\b(photographer|photography|photo editor|retoucher|second shooter)\b/i],
  ["Audio & music", /\b(audio|sound (designer|engineer|editor)|mixing|mastering|podcast|music|composer|a\/v technician|av technician|live sound|voice ?over)\b/i],
  ["Design & art", /\b(graphic designer|visual designer|brand designer|illustrator|artist|muralist|painter|art instructor|designer \(graphic\)|creative designer|3d (artist|designer)|concept artist)\b/i],
  ["Content & social", /\b(content (creator|producer|designer|creative)|social media|ugc|creative (assistant|coordinator|strategist)|copywriter|storyteller)\b/i],
];

// Titles that sound creative but are not (for example "Content Moderator", "Music Licensing Analyst" stays creative-adjacent; these do not).
const NOT_CREATIVE = /\b(moderator|software|engineer|developer|data (analyst|scientist)|sales|account executive|recruiter)\b/i;

export function creativeOf(j) {
  const title = String(j.title || "");
  if (NOT_CREATIVE.test(title)) return "";
  for (const [field, re] of CREATIVE_FIELDS) if (re.test(title)) return field;
  return "";
}

// Creative searches for "Find more jobs" (Himalayas full-text search). Edit data/sweep.json > creative to change them.
export const CREATIVE_SEARCH = {
  on: true,
  sources: [
    "himalayas:video editor", "himalayas:videographer", "himalayas:motion designer", "himalayas:content creator",
    "himalayas:graphic designer", "himalayas:creative director", "himalayas:art director", "himalayas:photographer",
    "himalayas:audio", "himalayas:podcast editor", "himalayas:AI video", "himalayas:social media",
  ],
  exclude: ["senior", "sr.", "sr ", "principal", "vp", "head of", "engineer", "developer", "intern", "sales"],
  maxScored: 20,
};
