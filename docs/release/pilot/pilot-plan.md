# Mobile enrollment pilot plan

Phase 6 pilot for phone enrollment in Jentra Employee and Jentra Sales (backend PR #48, apps PR #49).
It runs on real Android phones against the production project after the
[runbook](../first-release-runbook.md) and the [release gate](../release-gate.md) items for the
backend, with `20261214233629_department_branch_scope.sql`, `20261214234100_mobile_enrollment.sql` and the [group pilot changes](group-rehearsal.md) verified against the target history. Rehearse locally with synthetic data before the separately authorized physical device pilot.

## Scope

| Item | Pilot set-up |
|---|---|
| Organizations | **Org A** (the first pilot customer) and **Org B** (an internal test organization). |
| Branches | Org A has two branches, **A1** and **A2**. Org B has one, **B1**. |
| Managers | Org A: HR manager for A1, Sales manager for A1, HR manager for A2 (all branch-scoped, Phase 2 appointments). Org B: one owner acting as HR and Sales manager. |
| Shared logins | Each organization's authorized administrator sets and rotates its Employee and Sales logins. Department managers review individual requests in assigned locations. |
| People | **P1** and **P2** (A1 employees, enroll in Employee), **P3** and **P4** (A1 reps, enroll in Sales), **P5** (A2 employee), **P6** (Org B employee). |
| Phones | One Android phone per person, plus one spare phone for the phone change case. Android 10 or later. Note the model and Android version of each in the evidence. |
| Builds | Production-configured Employee and Sales APKs with `JENTRA_MOBILE_ENROLLMENT_CANDIDATE=true` (Sales also `FIELD_SALES_CANDIDATE_ENABLED=true`), the commit and SHA-256 from the release gate. |

Synthetic people are fine for Org B. Org A uses real staff who have agreed to take part; tell them
what the photo is for (the app shows the PDPA purpose notice before sending).

## Roles

| Role | Who | Does |
|---|---|---|
| Pilot lead | the owner | Runs the schedule, signs the exit decision. |
| Recorder | one person per session | Fills the evidence slots in [pilot-cases.md](pilot-cases.md). |
| Managers | as above | Review, approve, return, reject and revoke. |
| Participants | P1–P6 | Use their phones as the steps say. |

## Schedule

| Day | Cases |
|---|---|
| 1 | Set-up checks S1–S3, baseline enrollment C1–C3, organization and branch isolation C4–C5. |
| 2 | Wrong profile C6, duplicate submission C7, interrupted upload C8. |
| 3 | Phone change C9, password change C10, branch change C11, exit C12. |
| 4 | Re-run any failed case after its fix; exit review. |

## Evidence

- One folder per case outside the repo (photos of people never go in git), named
  `pilot-<yyyymmdd>/<case id>/`.
- Each case records: screenshots named in its evidence slot, the evidence query result as text, the
  time (Asia/Colombo) and the recorder's name.
- Evidence queries are read-only SELECTs. Run them in the SQL editor as the owner. Never paste a photo
  URL, request secret or password into the evidence.
- The filled [pilot-cases.md](pilot-cases.md) (text only) is committed with the release record.

## Exit criteria

The pilot passes when:

1. every case C1–C12 is **Pass**, or **Pass with note** where the note is accepted by the pilot lead;
2. no person ever saw another organization's or another branch's data;
3. every revoked phone lost access at once (no further successful API call after revocation);
4. no photo is readable without a reviewer's signed URL;
5. the purge job has run and deleted the photos of returned and rejected test requests older than 30
   days (or the check is scheduled and named in the release record if 30 days have not passed).

A failed case stops the release to more organizations until it is fixed and re-run.
