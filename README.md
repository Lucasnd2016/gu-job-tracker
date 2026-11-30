# Georgetown National Security Tech Job Tracker

Tracks non-engineering roles (and internships) at the companies on the 2026 NatSec100
list (natsec100.org) plus the legacy defense primes, pulled straight from each company's
hiring platform, and rates each role's fit for MBAs.

## Shared website
**https://lucasnd2016.github.io/gu-job-tracker/** works for anyone, on any device, with nothing to install.
## How it updates
GitHub updates the jobs and republishes the website **every day at 8 AM and 5 PM Eastern** on its own
computers (free for public repositories), so no one's laptop needs to be on. See
`.github/workflows/update-jobs.yml` and [HANDOFF.md](HANDOFF.md). It also updates whenever the settings
change. To run an extra update: the repository's **Actions** tab > **Update jobs** > **Run workflow**
(`Publish now.cmd` opens that page). If an update fails, GitHub emails the owner and the website shows a
warning banner. Run times are in `run-history.csv` on the `tracker-data` branch.

## Use it
- **On the web:** the link above.
- **From a local copy:** double-click `Run tracker.cmd`; it downloads the latest data from GitHub and opens
  `dashboard.html`.

Each run records when every job was first seen, so over time the dashboard shows what's new
and what's been taken down.

> **Taking over this tracker?** Start with [HANDOFF.md](HANDOFF.md).

## Ask in plain English
Type a question in the box at the top, e.g. *"Palantir jobs in the DC area"*,
*"MBA internships near Austin"* or *"finance jobs within 50 miles of Huntsville, AL"*, and the
dashboard sets its filters for you. It shows how it read the question so you can adjust. It
understands company names and nicknames, groups ("the primes", "startups"), places and distances,
role types, internships, "this week", "remote" and "strong fit". It's free and offline; it isn't AI.

## Find alumni (LinkedIn)
Every role has a **Find alumni** button. It opens LinkedIn in a new tab with a search already filled
in: alumni of your schools at that company, alumni in that kind of role there, or anyone at the
company with that title. LinkedIn runs the search under your own LinkedIn account. The dashboard
never reads, stores or copies anyone's LinkedIn information.

Set your schools in the sidebar under **My schools** (Georgetown University and Georgetown McDonough
are there by default). Each person's list is saved in their own browser. If you add a school's
LinkedIn page address (`linkedin.com/school/...`), its links use LinkedIn's more precise alumni tool.
Free LinkedIn accounts have a monthly limit on searches.

## Save roles for later (★ Saved)
Click **☆ Save** on any role (next to *Find alumni*). Click **★ Saved** above the list to see only
your saved roles, open or closed, whatever group or MBA-fit setting is on. You can also type "my saved
jobs" in the Ask box. If a company takes a saved role down, it stays in your list under "No longer
listed" with its original link.

## My searches
Set the filters you want (group, MBA fit, companies, role types, location, New, Type, keywords), open
**My searches**, name it and click **Save current search**. Pick it from the same menu any time to get
those filters back.

## Sign in with Google (Georgetown accounts)
Without signing in, saved roles, searches, 👍/👎 votes and schools are kept in your own browser.
**Sign in with Google** (top right, @georgetown.edu accounts only) keeps them in your account so they
follow you to any device. In the account menu you can also choose to keep your **resume-matching
profile** (skills, years, degree, clearance) in your account, so matches work on your phone too. **Your
resume itself is never uploaded.** Signing out clears your saved items from that browser (handy on
shared computers); they stay in your account. Uses Google's Firebase on its free plan; see HANDOFF.md.

## Match my resume / Compare my resume (free, no AI, stays on your device)
- **Match my resume** (next to *Show me*): drop in a resume as a PDF, Word (.docx) or text file, or
  paste it. The page reads it **in your own browser. It is never uploaded or sent anywhere**, and
  the tracker's owner can't see it. It's forgotten when you close the tab unless you tick
  *Remember my resume in this browser*.
- It shows what it found (years of experience from your dates, highest degree, clearance, your
  strongest role areas and the skills postings ask for), which you can correct, plus a short
  **resume check** (numbers in bullets, length, LinkedIn link, clearance listed, weak openers).
- Every role then gets a **Match %** under its MBA-fit badge, and **Show best matches first** sorts by
  it. Matches weigh the skills each posting asks for, how many of its qualification lines your
  resume shows, your strongest areas, years of experience, clearance and degree.
- **Compare my resume** (on every role, next to *Find alumni*) lists the posting's required and
  preferred qualifications marked ✓ on your resume / ◐ partly / ✕ not found, then **what's missing**:
  degree, years or clearance gaps, skills, and the posting's own words that aren't on your resume.
- It's a rules-and-keywords check, so it can miss experience described in different words. Edit
  the skills it found, or use the posting's wording in your resume.
- Behind it: `Quals.ps1` reads each posting's qualifications during the update (job boards that
  include descriptions cost nothing; others are read once per role, newest first, about 3 minutes
  per run). Skills it looks for are in `skills.json` (editable). PDF reading uses Mozilla's free
  pdf.js, bundled in `lib/pdfjs`.

## MBA fit (Strong / Possible / Hidden)
Every role gets a points score from simple, editable rules in `filters.json` -> `mbaFit`:
its category, its title (e.g. strategy, capture, FP&A = up; clerk, buyer, technician = down),
its level, and, where the company publishes them, pay, education asked for, and years of
experience. The dashboard shows **Strong + possible** by default. Hover a badge to see why.

## Always removed
- **Low pay:** full-time roles whose posted pay tops out below **$100,000/yr or $45/hr**
  (`filters.json` -> `payFloor`). Internships are never removed; roles that don't post pay are kept.
- **SkillBridge:** any role with SkillBridge in its title, department or job type
  (`filters.json` -> `excludeAnyField`).

## Near a location (10 / 25 / 50 / 100 miles)
Type any US city or town in the **Near** box, pick it, then choose a distance. Roles are sorted
nearest first and show their distance; **+ Remote** adds remote roles. Distances use the US Census
Bureau's public list of places (`data/places.js`, built by `Build-Places.ps1`). Roles whose posting
doesn't name a mappable US city (e.g. Workday's "2 Locations", overseas offices) are hidden
while a location is set; the dashboard says how many.

## Thumbs up / down feedback (free, no AI)
1. Click 👍 or 👎 on any role. 👍 makes it Strong, 👎 hides it. This works instantly in your browser.
2. Click **Export votes** in the side panel. It downloads `natsec-job-feedback-<date>.json`.
3. Upload that file into the repository's **`feedback`** folder on github.com (**Add file** > **Upload
   files** > **Commit changes**). Classmates can send you their exported files too; upload them all and
   votes are combined (more 👍 than 👎 = good fit).
4. The upload starts an update that applies the votes for everyone and writes `feedback-report.txt`
   (on the `tracker-data` branch), a list of roles where the votes disagreed with the rules and which
   rules were involved. Use it to adjust the points in `filters.json`.

## Files
| File | What it is |
|---|---|
| `companies.json` | The companies and which hiring platform/board each uses |
| `filters.json` | What counts as "non-engineering" (exclude list + categories) and the MBA-fit rules |
| `Update-Jobs.ps1` | Fetches jobs, updates history, scores MBA fit, writes the dashboard data |
| `dashboard.html` | The dashboard |
| `feedback/` | Exported 👍/👎 vote files |
| `Build-Places.ps1` | Rebuilds `data/places.js` from a newer Census places file (rarely needed) |
| `data/places.js` | US places with coordinates, for the Near filter |
| `data/jobs-db.json` | History of every job ever seen (don't delete: it's how "new" is tracked) |
| `data/jobs-data.js` | Filtered, scored data the dashboard reads |
| `data/feedback-report.txt` | Where votes disagree with the rules |
| `skills.json` | Skills the resume matcher looks for in postings and resumes (editable) |
| `Quals.ps1` | Reads each posting's qualifications for the resume matcher (used by `Update-Jobs.ps1`) |
| `data/quals-cache.json` | Qualifications already read, one entry per role |
| `data/quals-index.js`, `data/quals/` | Qualifications the dashboard reads (index + one file per company) |
| `lib/pdfjs/` | pdf.js (Mozilla, Apache-2.0) for reading PDF resumes in the browser; `Convert-PdfJs.ps1` updates it |

## Changing what's tracked
- **Roles:** edit `filters.json`. Remove a category to stop showing it, or add words to a pattern.
  Anything matching `exclude` (engineer, software, technician, …) is always hidden.
- **Companies:** add an entry to `companies.json`. Supported `ats` values: `greenhouse`, `ashby`,
  `lever`, `workday`, `rippling`, `pinpoint`, `applicantpro`, `talentbrew`, `successfactors`,
  `icims`, `eightfold`.

## Posting dates
Most platforms publish a posting date. Workday only says "Posted N days ago" (30+ shows as
"≤ date"). Where a platform publishes no date, the dashboard uses the date the tracker first
saw the role.
