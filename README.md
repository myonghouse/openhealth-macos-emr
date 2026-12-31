# OpenHealth EMR

[![Build](https://github.com/openhealth-fhir/openhealth-macos-emr/actions/workflows/build.yml/badge.svg)](https://github.com/openhealth-fhir/openhealth-macos-emr/actions/workflows/build.yml)

A local, single-user macOS 14+ chart and outpatient workflow app. English and Korean follow the system language. The demo contains fictional patients. Changes to the demo disappear when leaving it.

[Download OpenHealth EMR for macOS](https://github.com/openhealth-fhir/openhealth-macos-emr/releases/latest/download/OpenHealth-EMR-macOS.dmg) · [All releases](https://github.com/openhealth-fhir/openhealth-macos-emr/releases)

Open the disk image and drag **OpenHealth EMR** to Applications. The universal build supports Apple silicon and Intel.

![Schedule and chart review with synthetic data](docs/queue.png)

## Working with a patient

Choose a workspace, search by name, patient number or phone, then select a row. Verify name, date of birth and patient number before recording changes. The patient banner shows recorded allergy information. An empty list means no information is recorded.

1. **Patients** registers and updates demographics, coverage and emergency contacts. Choose **New visit** for a time slot or walk-in. Schedule filters include date and status. A reservation checks overlapping appointments for the same patient or clinician.
2. **Schedule** supports arrival, cancellation, rescheduling, no-show, waiting and in-visit status. Record several measurements in a single save. Open the encounter to save a SOAP draft, record a diagnosis and optional code, add orders and finalize. Finalized summaries are preserved. Corrections are dated addenda.
3. **Orders & results** tracks laboratory tests, imaging, procedures, referrals and local prescription records. A prescription requires a manual review of medications and allergies. There are no dose or interaction checks. Flag and acknowledge results, or amend them with a reason to reopen review.
4. **Billing** shows the selected visit ledger and filtered totals in KRW. Record charges, payments, refunds and charge reversals. These are local records only. There is no payment processing, insurance submission, e-prescribing or electronic order routing.
5. **Follow-ups** lists outstanding tasks through a selected date. Open the chart to manage conditions, medications, allergies, follow-ups, measurement trends and the versioned timeline.
6. From **Encounters → PDF**, export a local visit summary, medication list, referral list or account statement. PDFs are unencrypted copies. They carry no verified signature.

Select **Open records** and create a passphrase with at least 12 characters. Use **⇧⌘N** to register a patient, **⌘N** for a standalone visit note in an open chart and **⌘L** to lock. Five minutes of inactivity or sleep locks the private workspace. Save drafts before leaving. Unsaved forms are discarded on lock.

## Screenshots

| Workflow | English | 한국어 · 다크 모드 |
| --- | --- | --- |
| Schedule | [Light](docs/queue.png) | [예약·접수](docs/queue-ko-dark.png) |
| Patients | [Light](docs/registry.png) | [환자 관리](docs/registry-ko-dark.png) |
| New visit | [Light](docs/appointment.png) | [예약 입력](docs/appointment-ko-dark.png) |
| Overview | [Light](docs/overview.png) | [요약](docs/overview-ko-dark.png) |
| Encounters | [Light](docs/encounters.png) | [진료실](docs/encounters-ko-dark.png) |
| SOAP note | [Light](docs/soap.png) | [진료 기록](docs/soap-ko-dark.png) |
| Vitals | [Light](docs/vitals.png) | [활력징후](docs/vitals-ko-dark.png) |
| Orders and results | [Light](docs/orders.png) | [오더·결과](docs/orders-ko-dark.png) |
| Prescription record | [Light](docs/rx.png) | [처방 기록](docs/rx-ko-dark.png) |
| Billing | [Light](docs/billing.png) | [수납](docs/billing-ko-dark.png) |
| Visit ledger | [Light](docs/ledger.png) | [원장](docs/ledger-ko-dark.png) |
| Follow-ups | [Light](docs/recalls.png) | [후속 일정](docs/recalls-ko-dark.png) |
| Timeline | [Light](docs/timeline.png) | [진료 이력](docs/timeline-ko-dark.png) |
| Measurements | [Light](docs/trends.png) | [측정 추이](docs/trends-ko-dark.png) |
| Care plan | [Light](docs/care.png) | [관리 계획](docs/care-ko-dark.png) |
| Imaging | [Light](docs/imaging.png) | [의료 영상](docs/imaging-ko-dark.png) |
| Visit note | [Light](docs/visit.png) | [진료 메모](docs/visit-ko-dark.png) |
| FHIR import | [Light](docs/fhir.png) | [FHIR 가져오기](docs/fhir-ko-dark.png) |

## Connections

The integrated FHIRKit library powers both the chart importer and **Browse FHIR** (⇧⌘B). Use Connection to search by name, identifier or ID, inspect JSON and review trends without changing the chart. Closing the browser ends its session. To import into a verified chart, use **Import FHIR**. Enter an authorized HTTPS FHIR base URL, an optional session token and the exact Patient ID. The client also permits loopback HTTP for development. Choose Observation, Encounter, ImagingStudy, DiagnosticReport, Condition or MedicationRequest. Confirm the identity in the preview before linking the patient. A matching date of birth alone does not establish identity. If names differ, verify the patient independently and re-enter the exact ID. A profile or record change invalidates an open preview.

Imports are read-only local snapshots. The app records selected fields, source identifiers and import time. It never writes to FHIR. The preview reports omitted records. Unsupported dates, excluded statuses and invalid values may be omitted. Each request is limited to 20 pages, 1,000 records and 8 MiB of decoded resource JSON. Downloads stop on conflicting pages. Selected final quantitative observations with recognized LOINC codes and matching units can appear as readings. Other resources remain reference records. They never populate an active medication or problem list automatically. Explicit retractions returned during a later import close the matching local entry while preserving history. Missing resources and other remote changes still require independent verification.

**Imaging** opens an embedded viewer. Local files are independent of the chart. Verify patient identity before using them. For a verified clinic session the records view passes the selected series or instance to the embedded viewer in memory, checks study, series and instance UIDs, and closes the viewer when the session changes. The transport removes its temporary download after each request. Exported files can contain patient identifiers. Save edits before changing patients.

For a source build, check out [OpenHealth Imaging](https://github.com/openhealth-fhir/openhealth-swift-imaging-viewer) with its submodules as a sibling named `openhealth-swift-imaging-viewer`. Run `bash scripts/engine.sh` in the viewer checkout before building the EMR. The checkout must expose the `ImagingViewerUI` product.

## Storage and recovery

When no current file exists, unlocking a v0.1.0 workspace with its original passphrase makes an independently encrypted copy. Quit the previous version first. The original stays in place. Changes do not sync between versions. Once migrated, continue in the new app. The bundle identifier stays unchanged for upgrades.

The local file is `~/Library/Application Support/OpenHealthEMR/Records.emr`. CryptoKit AES-GCM authenticates the encrypted workspace. A per-file random salt and PBKDF2-HMAC-SHA256 derive the key from the passphrase. The app does not store the passphrase or FHIR bearer token. The encrypted file is limited to 16 MiB. One app instance at a time may hold the workspace open.

After a successful save the prior encrypted file is available as `Records.emr.backup`. Keep an independent encrypted backup and preserve the passphrase. For recovery, quit the app, preserve both current files elsewhere, then copy the known-good backup to `Records.emr` and unlock with the original passphrase. There is no password reset or automatic cloud sync.

## Build and review

Use Xcode 26+ with the macOS SDK. Run `swift test`, then `swift run OpenHealthEMR`. The [build workflow](https://github.com/openhealth-fhir/openhealth-macos-emr/actions) tests and packages an ad hoc signed universal app for Apple silicon and Intel with `bash scripts/package.sh`. The CI artifact is a development build. Use the signed release for installation. Maintainers can run `bash scripts/distribute.sh` with a local Developer ID signing identity in `SIGN_ID` and a Keychain notary profile in `NOTARY_PROFILE`. Recreate the synthetic screenshots with `bash scripts/screenshots.sh`.

[Review notes](docs/review.md) cover interface and behavior checks. This personal, single-user application has no clinical validation, multi-user access controls, authenticated clinician signatures or regulatory certification. It is unsuitable as a clinic’s production record system.

[Outpatient workflow coverage and remaining work](docs/emr-coverage.md)

## Independent server chart

Open a local patient outside sample mode and choose **EMR server**. Supply the HTTPS origin of the Spring gateway, a session-only bearer token and the independently verified server patient ID twice. Confirm the identity before reading. Review each append before sending. Closing the sheet or locking clears the connection. This workflow does not use a FHIR endpoint or upload your local chart.

The service checks the patient list and emr.read scope, plus emr.write for changes. Choose Custom to record a local type and a JSON map of string fields. See [workflow coverage](docs/emr-coverage.md).

Choose **Clinic desk** in the verified server sheet and enter the payer ID separately. Use the desk for registration, itemized charges, recorded receipts and refunds, local insurance preparation and daily reconciliation. The clinical and desk permissions are independent. See [desk permissions and limits](docs/emr-coverage.md#clinic-desk).
