# Handoff guide: Georgetown National Security Tech Job Tracker

This guide is for whoever takes over the tracker. It assumes no programming background.
`README.md` covers day-to-day use; this file covers owning and maintaining it.

## What it is
A dashboard of non-engineering, MBA-relevant job openings at:
- the companies on the 2026 NatSec100 list (all 100 that have a public job board),
- the legacy defense primes,
- other defense-tech companies like Palantir.

Twice a day (8 AM and 5 PM Eastern), GitHub runs the update on its own computers: it pulls every
open job straight from each company's own hiring platform, filters and scores them, and republishes
the website. **No one's computer needs to be on.** (Until Nov 29, 2026 this ran on the original owner's
laptop, which kept missing updates while asleep.)

**It costs nothing to run.** GitHub Actions and GitHub Pages are free for public repositories. No API
keys, no AI services, no paid software. The scripts are plain Windows PowerShell, so they also run on
any Windows computer if you ever need to.

## Where everything lives
- **GitHub repository** `Lucasnd2016/gu-job-tracker` (public):
  - branch **`main`**: the code and settings (`companies.json`, `filters.json`, `skills.json`, the scripts,
    `dashboard.html`, `feedback\` vote files, and the workflow `.github\workflows\update-jobs.yml`).
  - branch **`tracker-data`**: the saved data (`jobs-db.json` = every job ever seen and when, which is how
    "New: last 24 hours / 72 hours / this week" works; caches; qualifications). Each update replaces it
    with one fresh copy, so the repository doesn't grow. Don't edit it by hand.
- **Website**: https://lucasnd2016.github.io/gu-job-tracker/, published by the same workflow (GitHub Pages,
  Settings > Pages > Source = "GitHub Actions").
- **A local copy** (optional): a folder connected to the repository with Git. Handy for editing with
  Claude Code; `Run tracker.cmd` downloads the latest data into it and opens the dashboard.

## Taking over (about 10 minutes)
1. **Get access.** Either the old owner adds you as a collaborator (repository Settings > Collaborators),
   or transfers the repository to you (Settings > General > Transfer). A transfer changes the website
   address to `<your-username>.github.io/gu-job-tracker/`.
2. **Get notified when an update fails.** GitHub emails the person who last changed the schedule in
   `.github\workflows\update-jobs.yml`, so make one small edit to that file yourself on github.com (e.g. a
   comment), or ask the old owner to. Also check github.com > Settings > Notifications > Actions is on.
3. **(Optional) a local copy for editing:** install Git for Windows (free), then in PowerShell run
   `git clone https://github.com/<owner>/gu-job-tracker.git "GU Job Tracker"` and double-click
   `Run tracker.cmd` in that folder to download the data.

**Job type** (full-time / part-time / internship) comes from the job board where it says, or the title
(e.g. "PART-TIME"); everything else counts as full-time.

## How it works
GitHub runs `.github\workflows\update-jobs.yml` at 8:07 AM and 5:07 PM Eastern (it adjusts for daylight
saving time; GitHub sometimes starts scheduled runs a few minutes late). It also runs whenever code or settings
change on `main`. Each run:
1. restores the saved data from the `tracker-data` branch into `data\`,
2. runs `Cloud-Run.ps1`, which runs `Update-Jobs.ps1`. That script reads `companies.json`, downloads the open
   jobs from each board, keeps the history in `data\jobs-db.json`, applies `filters.json` (non-engineering
   categories, MBA-fit score, pay floor, SkillBridge exclusion), writes `data\jobs-data.js`, then (via
   `Quals.ps1`) reads the qualifications of roles that haven't been read yet for the resume matcher (up to
   15 minutes per run). `Cloud-Run.ps1` records the run (`data\run-status.js`, `data\run-history.csv`)
   and builds the website into `_site\` (`Publish-Site.ps1 -OutDir`),
3. saves `data\` back to `tracker-data`, and publishes the website to GitHub Pages.

A run takes about 20-40 minutes. If it fails, GitHub emails you (see "Taking over", step 2) and the
website shows a warning banner; the previous data stays up. The next scheduled run tries again.

The resume matcher in the dashboard runs entirely in each visitor's browser: resumes are never
uploaded, so there's nothing to store, secure or delete on your side.

## Files
| File / folder | What it's for | Edit it? |
|---|---|---|
| `dashboard.html` | The dashboard people use (published as the website's `index.html`) | Rarely |
| `companies.json` | Every company and the job board it's read from | Yes: add or remove companies |
| `filters.json` | What counts as a non-engineering role, MBA-fit scoring rules, pay floor, exclusions | Yes: tune the rules |
| `skills.json` | Skills the resume matcher looks for (name, pattern, role areas) | Yes: add skills, fix patterns |
| `feedback\` | 👍/👎 vote files exported from the dashboard | Upload vote files here |
| `career-sources.md` | Every job board in use and how each was verified | Keep it current |
| `.github\workflows\update-jobs.yml` | The GitHub schedule and steps | Only to change the times |
| `Update-Jobs.ps1` | The update engine | Only to support a new hiring platform |
| `Quals.ps1` | Reads each posting's qualifications for the resume matcher | Only if a job site changes its layout |
| `Cloud-Run.ps1` | What GitHub runs: the update, run record, website build | No |
| `Check-Boards.ps1` | Health check: every job board loads and belongs to the right company | Run it monthly |
| `Get-CloudData.ps1`, `Run tracker.cmd` | Download the latest data to a local copy and open the dashboard | No |
| `Publish now.cmd` | Opens the GitHub page where you can start an extra update | No |
| `Build-Places.ps1` | Rebuilds the US place list from a newer Census file | Rarely (every few years) |
| `lib\pdfjs\` | Mozilla's pdf.js, so the dashboard can read PDF resumes | No (`Convert-PdfJs.ps1` explains updating) |
| `Run-Daily.ps1`, `Install-DailyTask.ps1`, `Publish-Site.ps1` (upload part) | The old laptop-based schedule; now switched off automatically while the workflow file exists | No |
| `data\` | Generated data (lives on the `tracker-data` branch) | No |

## Common tasks
**Make a change** (any file on `main`). Easiest: on github.com open the file, click the pencil icon, edit,
then "Commit changes". Or edit a local copy and push it (Claude Code can do this for you). Changes to
`companies.json`, `filters.json`, `skills.json`, `dashboard.html`, the scripts or `feedback\` start an
update automatically, so the website reflects them in about 30 minutes.

**Run an extra update now:** repository > **Actions** tab > **Update jobs** (left) > **Run workflow** >
green **Run workflow**. (`Publish now.cmd` opens that page.)

**Add a company.**
1. Find its careers page and click through to the job list. The web address tells you the
   platform: `greenhouse.io`, `ashbyhq.com`, `lever.co`, `myworkdayjobs.com`, `icims.com`,
   `applicantpro.com`, `pinpointhq.com`, `rippling.com`, `eightfold.ai`, a SuccessFactors
   `/search/` page, or a Radancy (TalentBrew) `/search-jobs` page.
2. Copy a similar entry in `companies.json` and change the name and `id`. The `id` formats
   for each platform are in the existing entries.
3. Optional local test: `powershell -ExecutionPolicy Bypass -File .\Update-Jobs.ps1 -Only "Company Name"`.
4. Commit the change, and add the board to `career-sources.md`.

**Remove a company:** delete its entry from `companies.json`. Its roles disappear on the next update.

**Tune which roles show up or how they're rated:** edit `filters.json` (each section has a `_help` note)
and commit. `feedback-report.txt` on the `tracker-data` branch (written each update) shows where people's
👍/👎 votes disagree with the rules. Use it to decide what to change.

**Health check (run monthly, or when something looks off)**, from a local copy:
```
powershell -ExecutionPolicy Bypass -File .\Check-Boards.ps1
```
It confirms every board in `companies.json` still loads, still has jobs, and that its postings
actually name the company. That catches a company that switched job platforms (Slingshot Aerospace
did in Nov 2026) or a board that belongs to a same-named company. It takes under a minute and
writes `data\board-check.csv`. **OK** = good. **EMPTY** = no openings right now (check the
company's site). **CHECK** or **ERROR** = look into it; if Lockheed shows ERROR, its site is
probably rate-limiting, so run the check again later.

**Resume matcher qualifications:** each update reads up to 15 minutes' worth of postings that haven't been
read yet, newest first, so a big batch of new companies catches up over a few runs on its own. If you change
how qualifications are read in `Quals.ps1`, raise `$QUALS_PARSE` at its top (roles from job boards that
include descriptions are re-read for free); raising `$QUALS_VERSION` re-reads every posting (slow).

**A company shows in orange on the dashboard (couldn't be reached):**
1. Open its job board from `career-sources.md`.
2. If the company moved to a new careers site, update `companies.json`.
3. If it was a one-day outage, do nothing; the old roles stay visible until the next good update.
4. If a site keeps failing only on GitHub (some sites limit traffic from cloud servers), note it in
   `companies.json` -> `note`; its last-seen roles stay visible.

**Updates stopped running:** GitHub pauses scheduled workflows in a public repository after 60 days without
any activity. The data branch is updated twice a day, which normally counts, but if the Actions tab shows
"This scheduled workflow is disabled", click **Enable workflow**.

## The shared website (GitHub Pages)
- **Live at** https://lucasnd2016.github.io/gu-job-tracker/, served free by GitHub Pages. Each update
  publishes `index.html` (a copy of `dashboard.html`), `data\jobs-data.js`, `places.js`, `run-status.js`,
  the qualifications files (`quals-index.js`, `quals\`) and the PDF reader (`lib\pdfjs`).
- Settings > Pages > Source must stay **GitHub Actions**.
- To publish under your own account, transfer the repository (Settings > General > Transfer); the address
  becomes `<you>.github.io/gu-job-tracker/`.

## Sharing with classmates
- **Simplest:** send people the website link above.
- **Votes:** each person's 👍/👎 votes stay in their own browser until they click **Export votes**
  and send you the file. Upload the files into the repository's `feedback` folder (on github.com:
  open `feedback`, **Add file** > **Upload files** > **Commit changes**). That starts an update that
  combines everyone's votes. (Votes in a signed-in account aren't combined automatically; people still
  use **Export votes** for that.)

## Accounts (Sign in with Google)
- **What it is:** a "Sign in with Google" button that keeps each person's saved roles, saved searches,
  👍/👎 votes, schools and (only if they tick the box) resume-matching profile in their account, so it
  follows them across devices. Resumes themselves are never uploaded. Only `@georgetown.edu` Google
  accounts can sign in (Georgetown email runs on Google Workspace).
- **Where it lives:** a free Firebase project (Google), Spark plan with no billing account, so it can't
  charge anything; at classmate scale it stays far inside the free limits. Settings are in
  `firebase-config.js` (set it to `null` to switch sign-in off; everything else keeps working per browser).
  Each person's data is one Firestore record, `users/<their id>`.
- **Security rules** (Firebase console > Firestore Database > Rules). Each signed-in Georgetown user can
  read and write only their own record:
  ```
  rules_version = '2';
  service cloud.firestore {
    match /databases/{database}/documents {
      match /users/{uid} {
        allow read, write: if request.auth != null
          && request.auth.uid == uid
          && request.auth.token.email_verified == true
          && request.auth.token.email.matches('.*@georgetown[.]edu$');
      }
    }
  }
  ```
- **Firebase console checklist:** Authentication > Sign-in method > Google enabled; Authentication >
  Settings > Authorized domains includes the website's domain (`lucasnd2016.github.io`; add the new one if
  the repository moves). To allow other email domains, change `ALLOWED_DOMAIN` in `dashboard.html` and
  the rule above.
- **Taking over:** the old owner adds you to the Firebase project (Project settings > Users and
  permissions > Add member, role Owner). Firebase doesn't let you read people's records casually, and you
  shouldn't; the data belongs to each user.
- **Someone wants their data deleted:** Firebase console > Firestore Database > `users` > find the record
  whose `email` matches > delete it; and Authentication > Users > delete the user.

## Data sources and limits
- **Jobs** come from each company's public job board. See `career-sources.md`; every board there
  was checked by the original owner.
- **Startup list:** 2026 NatSec100, Silicon Valley Defense Group (natsec100.org).
- **Place coordinates** for the Near filter: U.S. Census Bureau Gazetteer (public domain).
- **Find alumni** only builds links into LinkedIn's own search. Nothing is pulled from LinkedIn,
  because LinkedIn doesn't allow outside apps to search its members and prohibits scraping. Keep it
  that way. If LinkedIn changes its search addresses, update `peopleSearch` / `alumniTool` in
  `dashboard.html`.
- **The resume matcher** is rules and keywords (`skills.json`, `Quals.ps1`, and the matching code in
  `dashboard.html`), not AI, and costs nothing to run. Resumes never leave the visitor's browser; keep
  it that way (don't add anything that uploads them). Qualification text shown in "Compare my resume"
  is quoted from each company's public posting.
- **The Ask box** understands plain English by matching company names, places, distances, role
  types and phrases like "internships" or "this week". It's not AI and won't handle every phrasing.
  It says how it read each question.
- **Not tracked:** General Dynamics Land Systems (careers site was offline), NASSCO (no public
  board found), Lockheed's engineering, technology and manufacturing areas (skipped on purpose),
  and pay or clearance filters (not built yet).

## Getting help
The code is commented in plain English. You can also open this folder in Claude Code and ask for
changes in your own words, e.g. "add Kratos to the tracker" or "show roles paying over $150k".
