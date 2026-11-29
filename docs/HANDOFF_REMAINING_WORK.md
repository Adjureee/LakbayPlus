# Handoff: remaining work on Lakbay+ (state on 2026-11-29)

For an agent or person continuing the work. **Every statement below is either (a) tied to a command or file you can re-run, or (b) marked UNVERIFIED.** Nothing here is a guess presented as fact.

## 0. Rules (read before touching anything)

1. **Evidence first.** For each task, run its "Check" command before changing anything and compare with "Expected". If the output differs, **stop and report the difference**; do not adapt the plan on your own.
2. **Do not invent.** If a file, value or behaviour is not shown by a command or a file you opened, write `UNVERIFIED` and ask. Line numbers drift: the server's cost string was at line 1387 earlier today and is at 1392 now, so **grep for the text, do not trust a line number**.
3. **No live model calls.** Groq's free tier is 200,000 tokens a day, shared with real users (source: owner's note dated 2026-11-19, so **dated**; re-probe before relying on it). A live accuracy run is Gemini only, at most 20 calls (`docs/AI_CHAT_ACCURACY_AUTOMATION_PLAN.md` section 7). Never call the production guest endpoint.
4. **Backend code and database changes need the owner's approval first** (`services/api/AGENTS.md`, working rules 1 and 3). Flutter-only changes do not.
5. **No AI attribution in commits or PRs** (owner's explicit instruction: no `Co-Authored-By` line). Never rewrite published history without an explicit ask; `main` was rewritten once, on request, today (section 1).
6. **Never commit** `apps/traveler_app/android/app/google-services.json` (it is untracked on purpose) or any `.env`.
7. **Standing contract:** `docs/AGENT_AUTONOMY.md` (commit `aba54a4`) governs hands-off execution and hard stops until revoked in writing. Never push or merge to `main` without explicit approval. The repo's merge convention is a branch, its commits, then a `--no-ff` merge commit titled `Merge: <summary>` (evidence: `git log main --oneline`, section 1).
8. Environment: Windows. Git Bash and PowerShell both work. "LF will be replaced by CRLF" warnings are normal. `flutter pub get` regenerates plugin-registrant files under `linux/`, `macos/` and `windows/`; treat that as noise, not part of a change.

## 1. Verified state (commands run on 2026-11-27)

| Fact | Command | Result seen |
|---|---|---|
| Date | `date` | 2026-11-27 |
| Branch tips | `git rev-parse --short main origin/main feat/flagship-audit-upgrade` | `main` = `origin/main` = `7f96ddb`; work on local branch `feat/flagship-audit-upgrade` (not pushed; `PR #2` still `feat/cycling-traffic`) |
| Working tree | `git status --short` | `?? apps/traveler_app/android/app/google-services.json` kept untracked on purpose |
| Recent main | `git log main --oneline -9` | F3 `7ef60aa`/`7f96ddb`, F2 `31a2ce9`/`ded5d88`, F1 `ddc2a89`/`599cb7c`, analytics `7424ffe`/`7560692` |
| Traveler Flutter analyze & suite (R1–R8) | `cd apps/traveler_app; flutter analyze --no-pub ; flutter test --no-pub -j 2` | `No issues found!` (`8.9s`); `03:30 +482: All tests passed!` |
| Admin Flutter analyze & suite (R6–R7) | `cd apps/admin_app; flutter analyze --no-pub --no-fatal-infos ; flutter test --no-pub -j 2` | `0` errors/warnings (`59` pre-existing Flutter 3.47 `deprecated_member_use` infos); `02:58 +114: All tests passed!` |
| **Full backend suite (R1–R8)** | `cd services/api; ./.venv/Scripts/python.exe -m pytest -q` | `1411 passed, 1 skipped, 93 warnings in 1049.00s (0:17:29)` (`0` failed). Skipped: `tests/test_app_assessments_postgres.py:184` (`LAKBAY_ASSESSMENT_TEST_DATABASE_URL` not set — live Postgres test **UNVERIFIED**) |
| Backend migration, script, trips & E2E verification | `cd services/api; ./.venv/Scripts/python.exe -m pytest tests/test_destination_media_migration.py tests/test_phase14_migrations.py scripts/test_enrich_davao_catalog.py tests/test_phase7_trips.py tests/e2e -q --tb=short` | `88 passed, 10 warnings in 134.39s` (`0` failed, `0` skipped) |
| PRs | `gh pr list --head feat/cycling-traffic --state open` | PR #2 open (`https://github.com/Adjureee/LakbayPlus/pull/2`, `feat/cycling-traffic` -> `main`, not merged) |
| Local git cleanup (A2) | `git worktree list`, `git stash list`, `git branch -v` | Only repo root worktree registered; `stash@{0}` dropped; `feat/analytics`, `feat/ux-f1..f3` deleted; branch `claude/keen-tereshkova-4312aa` kept; leftover folder `.claude/worktrees/keen-tereshkova-4312aa` unregistered from git but locked on disk by another Windows process |
| Backup branches | `git branch --list "backup/*"`, `git for-each-ref refs/original` | Kept intact: `backup/pre-rewrite-main` (`1a2b14d`), `backup/pre-strip-main` (`cd0fc41`), `refs/original/refs/heads/main` (`1a2b14d`) |
| History rewrite | `git reflog show main -3 --date=iso` | `main@{2026-11-27 01:55:00 +0800}: filter-branch: rewrite` (129 trailers removed per owner's request; **every hash on main changed**) |
| Unrelated remote branch | `git branch -r` | `origin/ui-ux-updates`; `git merge-base origin/ui-ux-updates main` printed nothing (no shared history) |
| Catalog snapshot | python reading `services/api/tests/accuracy/corpus/catalog.json` | 63 places, 41 with a photo, 36 with `estimated_cost > 0`, 45 distinct `category` values; file last committed 2026-11-20, so **a snapshot, not live data** |

(The 129 removed `Co-Authored-By: Claude` lines were counted before the push as 114 + 14 + 1.)

## 2. What is already done (do not redo)

- **F0:** baseline `docs/FLAGSHIP_UX_BASELINE.md`, user-test kit `docs/FLAGSHIP_UX_USER_TEST.md`; analytics and crash reporting (`apps/traveler_app/lib/services/analytics_service.dart`, `firebase_analytics_setup.dart`; off by default via D7 `21a1cbd`, off in debug builds via `kDebugMode`, off at startup via `AndroidManifest.xml`).
- **F1** plain wording and trip fixes, **F2** two clearly named planning doors, **F3** no wrong-place photos and travel times that name their start. Details and corrections are in `docs/FLAGSHIP_UX_PLAN.md` sections F1 to F3.
- **Cycling mode, live traffic, AI itinerary checks, hours/timeline fixes:** commit `de6b7d9` (message lists them).
- **Standing contract:** `docs/AGENT_AUTONOMY.md` (`aba54a4`).
- **A1 (full backend suite):** `1313 passed, 1 skipped` on `f429140`.
- **A2 (local git cleanup):** deleted `feat/analytics`, `feat/ux-f1..f3`, `stash@{0}`, and unregistered all 5 worktrees (backups preserved).
- **D3, D4, D5, D6, D7, D9:** plain route labels (`d8d4931`), `"Top 5 for you"` rename (`9b74e87`), 8-kind category taxonomy proposal (`96aa821`), live deactivation of duplicate `"Sky Deck Garden Cafe and Restaurant"` id `47` (`is_active=false`, 63 -> 62 active places, id `46` kept), opt-in analytics + consent prompt design doc (`21a1cbd`), removed outdated summary PDF & commute drafts JSON (`a29a843`).
- **R1–R8 Flagship Upgrade (`feat/flagship-audit-upgrade`):**
  - **R1–R2 (Routing & Live Traffic):** Contextual non-intrusive traffic status pill (`traffic-status-pill` + Satellite guard), chunked multi-day (`5–14` day / `>12` stop) road routing, partial multimodal sea/road geometry + `Retry` recovery (`apps/traveler_app` + `services/api/app/features/routes/*`).
  - **R3 (Mobile Route Map UX):** Compact AppBar, `DraggableScrollableSheet` (`route-itinerary-sheet`) with dynamic `boundsPadding` / `controlsBottomOffset`, `>=60%` map canvas visibility, `>=44dp` map controls.
  - **R4 (AI Plan Reliability):** Structured `answerChatDetail` chip submission + non-overwriting `planning_state` merge (`travel_repository.dart`) + surfaced blocking planning errors instead of masking with catalog drafts + short-answer recovery (`services/api/app/features/ai/*`).
  - **R5 (Flagship PDF Redesign):** Shared PDF design tokens (`pdf_design_tokens.dart`) aligned with `lakbay_theme.dart` across `TripPdfBuilder` and `TimelinePdfBuilder`.
  - **R6 (Trip Completion Lifecycle):** `trips.completed_at` column + Alembic migration `2026_11_27_0430_trip_completed_at.py` (`down_revision = "2026_11_27_0415"`), immutable archive reopen block (`409 trip_archived_immutable`), Traveler (`TripDetailScreen`, `MyTripsScreen`, `ProfileScreen`) & Admin (`TripsScreen`) lifecycle UI + `Past` filter.
  - **R7 (Catalog Enrichment & Media Clips):** Admin GIF/MP4 (<=15s) upload + Alembic migration `2026_11_27_0415_destination_media_clips.py`, live Davao enrichment ledger `docs/DAVAO_CATALOG_ENRICHMENT_LOG.md` (via `services/api/scripts/enrich_davao_catalog.py --apply`), Traveler `video_player` + `LakbayDestinationMedia` widget (poster/GIF without Cloudinary `f_auto`, muted looping clip <=15s, reduced-motion & unknown/overlength fallback).
  - **R8 (Discover Card Clarity):** Nullable `normalizeStayDurationType` (`null` when empty/unknown, no coercion from `overnightFee`), category pill overlays, explicit `Typical visit:` clock metadata in `ExploreScreen` and `TripDetailScreen`.
  - **Trip Planner Upgrade (2026-11-29):**
    - Backend: `PUT /api/v1/trips/{trip_id}/itinerary` (atomic day/stop replace + custom pins + pin locks + destination/cost recompute), `PATCH /api/v1/trips/{trip_id}` checklist persistence, additive Alembic migration `2026_11_29_1400_trip_planner_fields.py` (`alembic upgrade 2026_11_27_0430:2026_11_29_1400 --sql` verified), enriched `ITINERARY_RESPONSE_FORMAT` / `prompts.py`, and non-destructive scoped `POST /api/v1/ai/itineraries/refine` (`refine_service.py`) guaranteeing pinned-stop & scope preservation.
    - Traveler App: `TripItineraryController`, `CatalogStopPickerSheet`, `StopEditorSheet`, `TripTimelineDrawer`, `AiRefineDiffSheet`, `AiOptionComparisonSheet`, `ExploreMapSplitView` (desktop split-pane + mobile carousel/draggable sheet + `+ Add to Trip`), and interactive reorder/add/remove with live route refresh in `TripDetailScreen` & `TripRouteMapScreen`.
  - **UI/UX & HCI Redesign, Dynamic Top Picks & Admin Revamp (2026-11-29):**
    - Backend: `is_featured` + `featured_rank` on `Destination` + additive Alembic migration `2026_11_29_1600_destination_featured_picks.py` (`alembic upgrade 2026_11_29_1400:2026_11_29_1600 --sql` verified), `GET /api/v1/destinations/featured` (public, ordered by `featured_rank ASC NULLS LAST` with deterministic active fallback), admin-only `include_inactive=true` on `GET /api/v1/destinations`, and canonical Lakbay Teal/Cocoa Orange/White editorial styling in `services/api/app/features/reports/pdf.py`.
    - Traveler App: Branded Android Deep Teal (`#0D2E32`) launch splash + `LakbayLaunchSplash` vehicle-on-route animation, `DavaoHeroCarousel`, `KineticHeadline`, `AnimatedAiChatShowcase`, removal of legacy/non-Davao assets & fake stats (`1M+`, `50k+`, `Carla`, `Aleks`), canonical Teal `AuthScreen` + `PostAuthSetupScreen` for new Google accounts, scrollable Settings Preferences modal, live `WeatherForecastCard` with `°C`/`°F` unit support, dynamic Top Davao Picks on `refreshFromApi()`, and decluttered `TripRouteMapScreen` (`_showNearby = false`, consolidated Tools sheet).
    - Admin App: Removed dead `glass_card.dart` and 5 stub screens, rebuilt `DashboardScreen` with live KPIs & removed stale `accessPending: true`, added "Feature as Top Pick" toggle + inactive destination visibility in `DestinationsScreen`.
  - **Flagship Polish, QA Hardening & Live Catalog Enrichment (2026-11-29, Phases A–E):**
    - **Traveler App**: Verified `flutter analyze --no-pub` (`0` issues) and `flutter test --no-pub -j 2` (`497/497` passed).
    - **Admin App**: Closed all remaining controller leaks across `apps/admin_app/lib` — added `MapController.dispose()` in `sea_links_screen.dart`, `admin_map_pin_picker.dart`, `admin_trail_editor_dialog.dart`, and `destinations_map_view.dart`, and hardened `commute_section.dart` step removal with `ObjectKey(step)` + post-frame `TextEditingController` disposal (plus regression test in `commute_section_test.dart`); verified `flutter analyze --no-pub --no-fatal-infos` (`0` errors/warnings) and `flutter test --no-pub -j 2` (`115/115` passed).
    - **Backend**: Additive Alembic migration `2026_11_29_1900_trip_memories_is_public.py` verified offline via `alembic upgrade 2026_11_29_1600:head --sql`; mocked AI/route/memories/notifications pytest passing.
    - **Live Dev Admin Catalog Enrichment (`https://lakbay-api-rioi.onrender.com/api/v1`)**: Applied verified `PATCH /destinations/{id}` updates across 14 active Davao Region destinations (`IDs 2, 3, 6, 14, 15, 18, 34, 37, 51, 52, 54, 60, 62, 63`), 3 structured `PUT /destinations/{id}/prices` (`IDs 15, 62, 63` -> `data_quality=supported`), and 4 structured `PUT /destinations/{id}/hours` (`IDs 2, 14, 15, 63` -> `data_quality=supported`, with `operating_hours` text synced on `IDs 2, 14, 15`) strictly from public operator/LGU/Wikimedia sources; unverified fees, hours, and `typical_visit_min_minutes` intentionally left `null`. Mainland destinations keep `island_group=NULL` per canonical schema (`normalize_island_group(None) -> "mainland"`).
  - **Pending Owner Action on Backend Deploy:** Migrations `2026_11_27_0415`, `2026_11_27_0430`, `2026_11_29_1400`, `2026_11_29_1600`, and `2026_11_29_1900_trip_memories_is_public.py` are verified offline via `alembic upgrade --sql` only; do **not** run against live Postgres (`UNVERIFIED` live DDL) until reviewed/approved for deploy.
- **Project skills** under `.claude/skills/` (Claude Code format; their command lists are still a valid reference): `lakbay-verify`, `lakbay-ai-accuracy`, `lakbay-routing-geo`.

## 3. Tasks only the owner or a device can do (do not simulate)

| # | Task | Why it cannot be automated | Evidence it is open |
|---|---|---|---|
| H1 | Look at F1/F2/F3 on a phone: Home, Discover, Trips, the My Trips "+" sheet, the Discover tray's Plan sheet, a chat card for a place with no photo | needs a device | no phone check was ever done (UNVERIFIED visually) |
| H2 | Confirm analytics events arrive: build a **release or profile** build and watch Firebase DebugView | debug builds send nothing by design (`!kDebugMode`) | no event has been observed |
| H3 | Firebase console: enable Analytics and Crashlytics; update the Play **Data Safety** form | console access | not done |
| H4 | User test round 1 (5 to 8 travelers), fresh screenshots, taps and seconds to first result | people and a phone | `docs/FLAGSHIP_UX_BASELINE.md` section 4 lists these as "Still to measure" |
| H5 | Enter the remaining unverified catalog data in the admin app: **17 places without a photo, 22 without `estimated_cost` (`6` without `entrance_fee`), `3` without `operating_hours`** (live 2026-11-29 counts; down from the 2026-11-20 snapshot of 22/27) | admin access and real photos/prices | live `GET /api/v1/destinations?skip=0&limit=100` on 2026-11-29 (62 active destinations) |

## 4. Tasks an agent can do without a decision

**A1. Done (2026-11-27, commit `f429140`).**
- Command: `cd services/api; ./.venv/Scripts/python.exe -m pytest -q`
- Result: `1313 passed, 1 skipped, 87 warnings in 943.53s (0:15:43)` (0 failed). Skipped: `tests/test_app_assessments_postgres.py:184` (`LAKBAY_ASSESSMENT_TEST_DATABASE_URL is not set` — live Postgres test **UNVERIFIED**).

**A2. Done (2026-11-27).**
- Deleted branches `feat/analytics`, `feat/ux-f1`, `feat/ux-f2`, `feat/ux-f3` (after verifying `git diff --diff-filter=D --name-only <branch> main` empty for each), dropped `stash@{0}`, and unregistered all 5 worktrees.
- Kept `backup/pre-rewrite-main`, `backup/pre-strip-main`, `refs/original/refs/heads/main`, and branch `claude/keen-tereshkova-4312aa`.
- Leftover Windows folder `.claude/worktrees/keen-tereshkova-4312aa` is unregistered from git but could not be removed (`The process cannot access the file because it is being used by another process.`); delete manually once the locking process closes.

## 5. Decisions & task status (D1–D10)

| # | Item | Evidence / Status | Next step |
|---|---|---|---|
| D1 | **Done:** push `feat/cycling-traffic` and open PR into `main` | pushed to `origin/feat/cycling-traffic`; PR opened (not merged) | owner reviews & merges after H1 |
| D2 | **Closed (no change):** "Cost not listed" wording | owner decided to fix with data entry, not wording | handled via H5 |
| D3 | **Done (`d8d4931`):** plain-word route labels in `travel_models.dart` and `explore_screen.dart:2496-2497` | `Shortest order` / `Optimized order` / `Nearest stop first` / `Your stop order`; `Road distances` / `Straight-line estimate`; `+374` Flutter tests green | closed |
| D4 | **Done (`9b74e87`):** renamed `"Top-5 Match"` to `"Top 5 for you"` | `explore_screen.dart:332` and `high_grade_planner_test.dart:309`; tests green | closed |
| D5 | **Done — proposal only (`96aa821`):** 8-kind category taxonomy | `docs/CATEGORY_TAXONOMY_PROPOSAL.md` (45 snapshot categories -> 8 kinds; live DB **UNVERIFIED**) | owner review before any data/backend change |
| D6 | **Done (2026-11-27):** deactivated duplicate `"Sky Deck Garden Cafe and Restaurant"` id `47` on `https://lakbay-api-rioi.onrender.com/api/v1` | Live check compared 49 fields on ids `46` and `47` (only `destination_id`, `created_at`, `updated_at` differed); backed up both records outside git in scratchpad; `DELETE /destinations/47` -> HTTP 200 (`is_active=false`, `updated_at=2026-11-27T03:00:38.623127Z`); public `GET /destinations` now returns 62 active records with Sky Deck once (`id=46`). Reversible via `PATCH /destinations/47` `{"is_active": true}` | closed |
| D7 | **Done (`21a1cbd`):** analytics switched to opt-in (off by default) + consent prompt design doc | `analytics_service.dart`, `firebase_analytics_setup.dart`, `settings_screen.dart`, `analytics_service_test.dart` (`+374` green); design proposal at `docs/ANALYTICS_CONSENT_PROMPT_DESIGN.md` (not implemented) | publish privacy notice & approve prompt implementation later |
| D8 | **Closed (no change):** `place_added` event scope | owner decided no change | closed |
| D9 | **Done (`a29a843`):** removed `docs/Lakbay_Project_Summary.pdf` and `docs/commute_drafts_review.json` | `git rm` + `git ls-files` empty | closed |
| D10 | **On hold:** **F4** approved only after owner confirms H1; **F5** & **F6** on hold until G2 (user-test round 2) and G3 (two weeks of analytics) | `docs/FLAGSHIP_UX_PLAN.md` sections 1a, F4–F6 | wait for H1 confirmation before starting F4 |

## 6. Known limits (do not treat as bugs found today)

- Trips saved before F3 keep the photo they were saved with, so an old saved trip can still show a regional photo (`docs/FLAGSHIP_UX_PLAN.md`, F3 "Known gap").
- Removing a trip offers Undo for 6 seconds; if the app closes inside that window the cloud copy may come back on the next sync (comment on `removeSavedTripWithUndo` in `travel_repository.dart`).
- The persisted bucket-list key `'Island Garden City of Samal (IGaCoS)'` (grep in `travel_repository.dart`) is allow-listed in `apps/traveler_app/test/plain_words_test.dart` because changing it would orphan saved choices.
- The wording test also allow-lists the required "© Mapbox" credit in `lakbay_mapbox_widget.dart` and `mapbox_service.dart`; do not remove those credits.

## 7. Commands that were run and worked (copy, do not improvise)

```
# Flutter, from apps/traveler_app
flutter analyze --no-pub
flutter test --no-pub -j 2 test/<file>_test.dart      # one file
flutter test --no-pub -j 2                            # everything (about 2 minutes)

# Backend, from services/api
./.venv/Scripts/python.exe -m pytest -q tests/<file>.py

# Git, from the repo root
git fetch origin main
git rev-list --left-right --count main...origin/main   # expect "0 0" when in sync
```

## 8. How to report each task

For every task, reply with: (1) the check command and its exact output, (2) what you changed (file paths), (3) the command that proves it and its output, (4) anything you could not verify, marked `UNVERIFIED`. If a step needs a decision from section 5 or a device from section 3, stop and say so; do not fill the gap.
