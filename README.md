# Apply Deck

A Mac app that finds jobs that fit your life, writes your resume and letters for each one, helps you fill in the forms, and shows where each job can lead.

It comes empty. There is no personal information in it. The first time you open it, it asks for your own answers and your own AI.

## What you need

- A Mac with macOS 13 or newer
- [Node.js](https://nodejs.org) 20 or newer
- Apple's command line tools: `xcode-select --install`
- An AI (optional): a Claude plan, an API key (Claude, OpenAI, Gemini, OpenRouter), or a local model with Ollama or LM Studio

The job boards in this version search for remote jobs open to people in the US.

## Install

    npm install
    deck/build.sh
    open "Apply Deck.app"

Keep the app in this folder. It uses the files next to it.

To use your Claude plan, install Claude Code and sign in one time (`claude`). The app then needs no key.

## First run: Set up

1. **Your AI.** Pick one, connect it, and test it. You can also go on without one.
2. **About you.** Name, contact details, city.
3. **Your work so far.** Drop a resume and your AI copies the facts into boxes you can check, or type your jobs.
4. **What you want.** Jobs you want now, career goals, pay, hours, and things you will not do. The job search uses these answers.
5. **Form answers.** Work authorization, and optional personal questions. If you save no answer, the app asks you on each form.

Open Set up again at any time with the person button.

## What it does

- **To apply:** job cards with two scores. *Quick success* is how fast the job can turn into paid work. *Lifestyle fit* is how well it fits your pay, schedule and goals.
- **New jobs:** one button searches the job boards and puts what it finds at the top of your list.
- **No repeats:** a job you applied to goes grey at the end of the list, and the same job listed again goes grey too. Browse and Any job warn you, and the search leaves it out.
- **Browse new jobs:** look through listings in the app. The resume and letter beside the page change to fit the open job.
- **Apply window:** fills in what it knows and asks you the rest on question cards, with a plain explanation of each question.
- **Any job:** paste a link or a description from any site and get a one-page resume and a letter for it. The application then opens in the app and is filled for you to check. You press Submit.
- **Answers:** drafts answers for applications you fill in by hand.
- **Path:** when you get a job, press **I got this job**. The app shows the skills the job gives you, three directions it can open, the roles on each one, and what is still to learn. Mark a skill when you can do it, and it goes into your profile. Each new job you take builds on the last one. **Where can this lead?** on any card looks ahead before you apply.
- **Coach:** talk about how to get more callbacks, with real counts from your saved listings.

Path times and pay ranges are estimates from your AI. The app shows numbers from your saved listings next to them.

## Privacy

- Your data stays in `data/` and `exports/` on your Mac. Git ignores both folders.
- API keys go into the macOS Keychain only.
- Your AI gets your work history when it writes for you. It does not get your email, phone or personal form answers.
- Each permission lasts for one session and ends after 45 minutes without activity. You can say no to each one and still use the app.

## Rules the app follows

- It never presses Submit, accepts an agreement, or completes a person check. You do that.
- It never invents experience. It uses only facts from your profile and your resume.
- It does not read LinkedIn, Indeed, Glassdoor or ZipRecruiter pages, because those sites do not allow it. Copy the description yourself.

## For developers

- `deck/*.swift` is the Mac app. `deck/*.mjs` and `lib/` are the scripts it runs. `deck/engine.js` reads the forms.
- `data/profile.json` can have `writing_rules`: a list of sentences your AI must follow in everything it writes for you.
- `npm start` opens an older web version on http://localhost:3127. `npm run demo` runs it with sample AI answers.
- Optional: `.env.example` shows how to score jobs with a cheaper model.
