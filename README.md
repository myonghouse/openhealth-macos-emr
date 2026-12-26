# OpenHealth Family

[![Build](https://github.com/myonghouse/openhealth-macos-emr/actions/workflows/build.yml/badge.svg)](https://github.com/myonghouse/openhealth-macos-emr/actions/workflows/build.yml)

A personal family chart for macOS 14 or later. Keep a separate history for each person, record visits, follow measurements over time and prepare for the next appointment. English and Korean are supported. SwiftUI uses native toolbar controls and Liquid Glass on macOS 26+, with a material fallback.

[Download the macOS installer](https://github.com/myonghouse/openhealth-macos-emr/releases/latest/download/OpenHealth-Family-macOS.dmg) · [Release notes and checksums](https://github.com/myonghouse/openhealth-macos-emr/releases/latest)

Open the disk image and drag **OpenHealth Family** to Applications. The universal build supports Apple silicon and Intel.

![Sample family overview](docs/overview.png)

## Try the sample family

The first launch opens fictional charts. Sample changes stay in memory. Select Mina Park, open the FHIR toolbar action and preview `demo-1042`. The sample client works offline. Test the timeline, follow-ups and measurement filters without entering personal information.

| Workflow | English | 한국어 |
| --- | --- | --- |
| Overview | [Family](docs/overview.png) | [가족 요약](docs/overview-ko-dark.png) |
| Visits | [Visit note](docs/visit.png) | [진료 기록](docs/visit-ko-dark.png) |
| Timeline | [History](docs/timeline.png) | [진료 이력](docs/timeline-ko-dark.png) |
| Measurements | [Trends](docs/trends.png) | [측정 추이](docs/trends-ko-dark.png) |
| Care | [Care plan](docs/care.png) | [관리 계획](docs/care-ko-dark.png) |
| Imaging | [Studies](docs/imaging.png) | [영상 검사](docs/imaging-ko-dark.png) |
| FHIR | [Import preview](docs/fhir.png) | [가져오기 확인](docs/fhir-ko-dark.png) |

## Personal workspace

Select **Personal workspace**, choose a unique passphrase of at least 12 characters and add one member at a time. Only store records you have permission to manage. Select the avatar to edit a profile. Use **⌘N** for a visit, **⇧⌘N** for a member and **⌘L** to lock the chart. Inactivity for five minutes or system sleep locks a personal workspace and discards unsaved forms.

- Record the reason for a visit, subjective symptoms, objective findings, assessment and plan. Open a saved item to revise it, mark a follow-up complete or view previous versions. Closed entries stay in the timeline.
- Review medications, conditions and allergies in **Care plan**. Missing entries mean information has not been recorded. The app does not check doses or interactions.
- Trend individual readings by metric and period. Only active measurements in the matching unit appear together. Charts show recorded values without clinical interpretation.

## Connections

[OpenHealth for Mac](https://github.com/myonghouse/openhealth-macos-app) supplies the pinned FHIRKit client. Enter an authorized HTTPS FHIR base URL, an optional session token and the exact Patient ID. The client also permits loopback HTTP for development. Choose Observation, Encounter, ImagingStudy, DiagnosticReport, Condition or MedicationRequest. Confirm the identity in the preview before linking the patient. A matching date of birth alone does not establish identity. If names differ, verify the patient independently and re-enter the exact ID. A profile or record change invalidates an open preview.

Imports are read-only local snapshots. The app records selected fields, source identifiers and import time. It never writes to FHIR. The preview reports omitted records. Unsupported dates, excluded statuses and invalid values may be omitted. Each request is limited to 20 pages, 1,000 records and 8 MiB of decoded resource JSON. Downloads stop on conflicting pages. Selected final quantitative observations with recognized LOINC codes and matching units can appear as readings. Other resources remain reference records. They never populate an active medication or problem list automatically. Explicit retractions returned during a later import close the matching local entry while preserving history. Missing resources and other remote changes still require independent verification.

**Imaging** shows study notes and FHIR ImagingStudy summaries. It opens the separately installed [OpenHealth Imaging](https://github.com/myonghouse/openhealth-swift-imaging-viewer/releases) app. Select the local DICOM files there and independently check patient identity. This handoff sends no chart data and does not retrieve pixels from a PACS.

## Storage and recovery

The local file is `~/Library/Application Support/OpenHealthFamily/Family.emr`. CryptoKit AES-GCM authenticates the encrypted household. A per-file random salt and PBKDF2-HMAC-SHA256 derive the key from the passphrase. The app does not store the passphrase or FHIR bearer token. The encrypted file is limited to 16 MiB. One app instance at a time may hold the workspace open.

After a successful save the prior encrypted file is available as `Family.emr.backup`. Keep an independent encrypted backup and preserve the passphrase. For recovery, quit the app, preserve both current files elsewhere, then copy the known-good backup to `Family.emr` and unlock with the original passphrase. There is no password reset or automatic cloud sync.

## Build and review

Use Xcode 26+ with the macOS SDK. Run `swift test`, then `swift run FamilyEMR`. The [build workflow](https://github.com/myonghouse/openhealth-macos-emr/actions) tests and packages an ad hoc signed universal app for Apple silicon and Intel with `bash scripts/package.sh`. The CI artifact is a development build. Use the signed release for installation. Maintainers can run `bash scripts/distribute.sh` with a local Developer ID signing identity in `SIGN_ID` and a Keychain notary profile in `NOTARY_PROFILE`. Recreate the synthetic screenshots with `bash scripts/screenshots.sh`.

[Review notes](docs/review.md) cover interface and behavior checks. This personal, single-user application has no clinical validation, multi-user access controls, chart sign-off or regulatory certification. It is unsuitable as a clinic’s production record system.
