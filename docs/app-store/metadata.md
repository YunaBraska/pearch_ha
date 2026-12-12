# App Store listing

This file is the review source for the PearchHA App Store Connect record. The public listing and privacy page must match it.

After a successful app snapshot on `main`, the shared workflow signs and uploads
the build to TestFlight. Product-page changes alone do not trigger an upload.
For a manual upload, run Snapshot on `main` with `app_store_candidate=true`.
Neither path publishes a release or submits the app for review.

| Field | Value |
| --- | --- |
| Bundle ID | `berlin.yuna.pearchha` |
| SKU | `berlin.yuna.pearchha` |
| Primary category | Lifestyle |
| Secondary category | Utilities |
| Support URL | `https://github.com/YunaBraska/pearch_ha/issues` |
| Privacy URL | `https://yunabraska.github.io/pearch_ha/privacy.html` |

## English (U.S.)

**Name:** PearchHA

**Subtitle:** Home Assistant in your menu bar

**Promotional text:** Keep rooms, controls and history one click away on your Mac.

**Keywords:** home assistant,smart home,menu bar,rooms,automation,home

**Description:**

PearchHA puts the rooms, values, history and controls you care about into a native macOS menu-bar app. Connect to your own Home Assistant instance, choose the useful entities and keep a quick check from turning into a dashboard session.

PearchHA keeps your Home Assistant connection on your Mac and talks directly to the instance you select. Use focused history, readable rooms and capability-aware controls for the small actions that belong between everything else.

## App review answers

- Content rating: no age-restricted content, user-generated content or advertising.
- Privacy: no data collected by the developer or third-party analytics partners.
- Review note: the reviewer needs a reachable Home Assistant instance and a test account. The app stores its token in Keychain and connects directly to that instance.
- Screenshots: `docs/app-store/screenshots/mac/en-US/settings.jpg` is 1280×800 with no alpha channel. Add up to nine further real macOS screenshots in the same accepted format.
