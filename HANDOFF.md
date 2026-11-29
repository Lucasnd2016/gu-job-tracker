# Handoff guide: Georgetown National Security Tech Job Tracker

This guide is for whoever takes over the tracker. It assumes no programming background.
`README.md` covers day-to-day use; this file covers owning and maintaining it.

## What it is
A dashboard of non-engineering, MBA-relevant job openings at:
- the companies on the 2026 NatSec100 list (all 100 that have a public job board),
- the legacy defense primes,
- other defense-tech companies like Palantir.

Each morning a Windows scheduled task pulls every open job straight from each company's own
hiring platform, filters and scores them, and rebuilds the dashboard.

**It costs nothing to run.** No accounts, no API keys, no AI services, no paid software.
Everything runs on one Windows computer using the built-in Windows PowerShell.

## Taking over: setup on your computer (about 5 minutes)
1. **Copy the whole folder** to your computer, for example `Documents\GU Job Tracker`.
   Keep the `data` folder: `data\jobs-db.json` holds the history of when every job was first
   seen (date and, since Nov 27, 2026, time), which is how the "New: last 24 hours / 72 hours / this week"
   filter works. Job type (full-time / part-time / internship) comes from the job board where it says, or the
   title (e.g. "PART-TIME"); everything else counts as full-time.
2. **Open the folder in File Explorer**, click the address bar, type `powershell` and press Enter.
   A window opens in that folder.
3. **Turn on the daily refresh** by running:
   ```
   powershell -ExecutionPolicy Bypass -File .\Install-DailyTask.ps1
   ```
   It sets updates at 8:00 AM and 5:00 PM daily with a 25-minute limit, pointed at wherever the folder is,
   and allowed to wake the computer from sleep. Also turn on **Allow wake timers** (Power Options >
   Change advanced power settings > Sleep) for battery and plugged-in; the installer warns if it's off.
   Re-run it any time you move the folder.
4. **Do a first refresh now:** double-click `Run tracker.cmd`. It takes 15–30 minutes and opens
   the dashboard when done.
5. **On the old owner's computer,** turn their copy off so two computers aren't both running it:
   ```
   powershell -ExecutionPolicy Bypass -File .\Install-DailyTask.ps1 -Remove
   ```

**Requirements:** Windows 10 or 11, an internet connection, and the computer on, asleep or able to wake
at 8 AM and 5 PM. A sleeping computer is woken and kept awake until the update is uploaded. A computer
that's shut down or out of battery can't be woken; the update runs the next time it's on.

## How it works (one paragraph)
`Run-Daily.ps1` (started by the scheduled task) runs `Update-Jobs.ps1`, which:
- reads `companies.json` (which job boards to read),
- downloads the open jobs from each one,
- keeps a history in `data\jobs-db.json`,
- applies the rules in `filters.json` (non-engineering categories, MBA-fit score, pay floor,
  SkillBridge exclusion),
- writes `data\jobs-data.js`,
- then (via `Quals.ps1`) reads the qualifications of new roles for the resume matcher, for at most
  3 minutes and never past minute 21 of the run, and writes `data\quals-index.js` + `data\quals\`.
  Roles it doesn't get to are read on the next run.

The resume matcher in the dashboard runs entirely in each visitor's browser: resumes are never
uploaded, so there's nothing to store, secure or delete on your side.

`dashboard.html` reads that file. There is no server or database; it's all files in this folder.
If a refresh runs past 25 minutes or fails, `Run-Daily.ps1` stops it, pops up a Windows
notification, and shows a warning banner on the dashboard.

## Files
| File / folder | What it's for | Edit it? |
|---|---|---|
| `dashboard.html` | The dashboard people use | Rarely |
| `companies.json` | Every company and the job board it's read from | Yes: add or remove companies |
| `filters.json` | What counts as a non-engineering role, MBA-fit scoring rules, pay floor, exclusions | Yes: tune the rules |
| `Update-Jobs.ps1` | The refresh engine | Only to support a new hiring platform |
| `Run-Daily.ps1` | Runs the refresh with the time limit and alerts | No |
| `Install-DailyTask.ps1` | Turns the 8 AM / 5 PM updates on, off, or moves them | Run it, don't edit |
| `Check-Boards.ps1` | Health check: every job board loads and belongs to the right company | Run it monthly |
| `Run tracker.cmd` | Double-click for a refresh right now | No |
| `Build-Places.ps1` | Rebuilds the US place list from a newer Census file | Rarely (every few years) |
| `career-sources.md` | Every job board in use and how each was verified | Keep it current |
| `feedback\` | 👍/👎 vote files exported from the dashboard | Drop vote files here |
| `skills.json` | Skills the resume matcher looks for (name, pattern, role areas) | Yes: add skills, fix patterns, then `-RebuildOnly` |
| `Quals.ps1` | Reads each posting's qualifications for the resume matcher | Only if a job site changes its layout |
| `lib\pdfjs\` | Mozilla's pdf.js, so the dashboard can read PDF resumes | No (`Convert-PdfJs.ps1` explains updating) |
| `data\` | Generated data. **Back up `jobs-db.json`** (job history) | No |

## Common tasks
**Add a company.**
1. Find its careers page and click through to the job list. The web address tells you the
   platform: `greenhouse.io`, `ashbyhq.com`, `lever.co`, `myworkdayjobs.com`, `icims.com`,
   `applicantpro.com`, `pinpointhq.com`, `rippling.com`, `eightfold.ai`, a SuccessFactors
   `/search/` page, or a Radancy (TalentBrew) `/search-jobs` page.
2. Copy a similar entry in `companies.json` and change the name and `id`. The `id` formats
   for each platform are in the existing entries.
3. Test it with `powershell -ExecutionPolicy Bypass -File .\Update-Jobs.ps1 -Only "Company Name"`.
4. Add the board to `career-sources.md`.

**Remove a company:** delete its entry from `companies.json`. Its roles disappear on the next refresh.

**Tune which roles show up or how they're rated:** edit `filters.json`. Each section has a
`_help` note. After saving, apply the changes in seconds without re-downloading:
```
powershell -ExecutionPolicy Bypass -File .\Update-Jobs.ps1 -RebuildOnly
```
`data\feedback-report.txt` (written after each refresh) shows where people's 👍/👎 votes disagree
with the rules. Use it to decide what to change.

**Health check (run monthly, or when something looks off):**
```
powershell -ExecutionPolicy Bypass -File .\Check-Boards.ps1
```
It confirms every board in `companies.json` still loads, still has jobs, and that its postings
actually name the company. That catches a company that switched job platforms (Slingshot Aerospace
did in Nov 2026) or a board that belongs to a same-named company. It takes under a minute and
writes `data\board-check.csv`. **OK** = good. **EMPTY** = no openings right now (check the
company's site). **CHECK** or **ERROR** = look into it; if Lockheed shows ERROR right after a
refresh, its site is just rate-limiting, so run the check again later.

**Resume matcher: catch up on qualifications** (e.g. after adding several companies). Normal runs read
new roles' qualifications for up to 3 minutes. To read everything outstanding in one go (can take an
hour; don't run it near 8 AM or 5 PM):
```
powershell -ExecutionPolicy Bypass -File .\Update-Jobs.ps1 -QualsOnly -QualsMinutes 90
```
If you change how qualifications are read in `Quals.ps1`, raise `$QUALS_PARSE` at its top: roles from job
boards that include descriptions are re-read for free. Raising `$QUALS_VERSION` re-reads every posting (slow).

**A company shows in orange on the dashboard (couldn't be reached):**
1. Open its job board from `career-sources.md`.
2. If the company moved to a new careers site, update `companies.json`.
3. If it was a one-day outage, do nothing; the old roles stay visible until the next good refresh.

**Refreshes keep running past 25 minutes:**
1. Check `data\run-history.csv` for timings.
2. Raise the limit with `Install-DailyTask.ps1 -LimitMinutes 35`.
3. Lockheed Martin's site is the slowest, because it limits how fast it can be read.

## The shared website (GitHub Pages)
- **Live at** https://lucasnd2016.github.io/gu-job-tracker/, served free by GitHub Pages from the public
  repository `Lucasnd2016/gu-job-tracker`. After each morning refresh, `Run-Daily.ps1` runs
  `Publish-Site.ps1`, which uploads only `index.html` (a copy of `dashboard.html`), `data\jobs-data.js`,
  `places.js`, `run-status.js`, the qualifications files (`quals-index.js`, `quals\`) and the PDF reader
  (`lib\pdfjs`). Each upload replaces the previous one, so the repository stays small.
- **If an upload fails,** you get a Windows notification, and details are in `data\last-publish-errors.log`.
  Usually the GitHub sign-in expired: double-click `Publish now.cmd` and sign in again in the browser.
- **Taking over publishing:** either (a) the old owner adds you as a collaborator on the repository
  (Settings, then Collaborators), or (b) you create your own empty public repository, then run
  `Publish-Site.ps1 -Repo https://github.com/<you>/<repo>.git` once and turn on Pages
  (Settings, then Pages, then Deploy from a branch, main, / (root)). Option (b) changes the link.
  Needs Git for Windows (free) installed.
- Don't edit files on GitHub directly; the next upload overwrites them.

## Sharing with classmates
- **Simplest:** send people the website link above. Only the owner's computer runs the daily refresh.
- **Votes:** each person's 👍/👎 votes stay in their own browser until they click **Export votes**
  and send you the file. Put the files in `feedback\`, and the next refresh combines them for
  everyone.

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
