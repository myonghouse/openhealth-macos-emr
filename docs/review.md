# Evaluation notes

The review used a fictional household, generated measurements, a local test file and the offline FHIRKit client. No patient files, live FHIR servers or clinic workflows were used. These checks do not establish medical accuracy or regulatory compliance.

## Five interface reviews with agy

| Pass | Evidence | Changes |
| --- | --- | --- |
| 1 | SwiftUI layout, toolbar and input labels | Added accessibility names, flexible tab heights and a labeled timeline filter. |
| 2 | Family overview screenshot | Moved Liquid Glass behind the controls, strengthened action contrast and removed truncation at line breaks. |
| 3 | Timeline and trend screenshots | Separated future items from history, added time ranges and inset chart points. |
| 4 | Care and imaging screenshots | Removed unrelated lab reports from imaging and show the viewer action according to installation state. |
| 5 | Korean dark appearance screenshots | Localized calendar and relative dates, adjusted the systolic color and moved the unit label away from tick labels. |

## Five adversarial behavior reviews with agy

| Pass | Scenario | Response |
| --- | --- | --- |
| 1 | Edit replay and record ownership | Checked prior versions and ownership, ignored unchanged local edits and rejected stale import previews. |
| 2 | FHIR observations and result pages | Limited imports, checked repeated pages, excluded invalid statuses and kept unsupported measurements out of trends. |
| 3 | Vault lifecycle | Serialized saves, rechecked the locked file, staged first creation and preserved a previous encrypted copy. |
| 4 | Inactivity and chart switching | Kept the event monitor on a stable root, avoided repeated locking and kept the active member visible during search. |
| 5 | Form behavior | Checked the selected member on close and the workspace session on import. Added preview navigation and stopped accepting edits to a pending request. |

Run `swift test` for the chart and storage regressions. The checks cover synthetic imports for six FHIR resource types, mismatched birthdays, stale edits and previews, duplicate links, chart ownership, SOAP note preservation, measurement order, history and encrypted storage. The UI checks are visual and source reviews, not automated end-to-end testing.

Known limits include manual patient confirmation, no reconciliation of deleted remote resources, no live device or PACS connection, a single local passphrase and no independent audit service. The vault backup covers one earlier save. Keep a separate encrypted backup.
