# RUNBOOK 2: Daily operations

Applies to BulkReg **4.7.0**. Environment: one mail cluster of 4 RHEL servers (DC1, DC2 = home servers; DR1, DR2 = replicas), agents run from bulkreg.nsf > **Actions > BulkReg** in the Windows Domino Administrator client.

Use this runbook every working day to register new DirSync users and keep the system healthy. If a check below fails, or users are missing, duplicated or half-registered, switch to **`RUNBOOK-1-check-reconcile-repair.md`**.

> **Not yet run against production.** Do the 2-user pilot (first time only, step R0) before the first real batch.

**Golden rules**

1. `DryRun=1` is the normal state. It is `0` only while one live run (03, 08 or 10) runs, then straight back to `1`. Agents 08 and 10 read `DryRun` from the ini: there is no separate dry-run question.
2. Every live run asks you to type a word (the batch ID, `REPAIR`). Type it only after you have read the dry-run result.
3. One batch at a time per machine. A batch is registered live only once.
4. To stop: `scripts\windows\bulkreg.cmd Stop`. To continue later: `bulkreg.cmd Unstop`, then run the same agent again (it resumes).
5. Passwords, ID files and batch files contain secrets or personal data. They stay in `C:\BulkReg\`; never e-mail or commit them.

Helper commands below are run in a Command Prompt on the workstation from the kit folder: `scripts\windows\bulkreg.cmd <command>`.

---

## Day at a glance

| When | Steps | Time (rough) |
|---|---|---|
| Start of day | S1–S5 | 10 min |
| Register new users (per batch) | R1–R11 | 1–3 h per 1,000 users |
| End of day | N1–N4 | 10 min |
| Weekly | W1–W2 | 1–2 h |
| Monthly | M1–M2 | 30 min |

---

## S. Start of day (read-only, 10 min)

| # | Do | OK when | If not |
|---|---|---|---|
| S1 | `bulkreg.cmd Check` | No errors | Fix the reported item |
| S2 | `bulkreg.cmd Batches` | No batch `OPEN` or `STOPPED HALF WAY` from an earlier day | Finish it (R6 again, it resumes) or see Runbook 1, D1 |
| S3 | Open `bulkreg.ini`: `DryRun=1`. No `STOP.txt` left (`bulkreg.cmd Unstop` if you no longer need it). | Both true | Correct it |
| S4 | On a DC server console: `show cluster` | All 4 members reachable | **Do not register today.** Fix the server, or escalate |
| S5 | Log database `bulkreg_log.nsf`, view **6 - Problems**: entries since yesterday | Nothing new and unexplained | Read the entry; if users are affected use Runbook 1 |

---

## R. Register new users (one batch)

**R0. First time only:** run R1–R11 once with a **2-user pilot** batch (set `Include=N` on all other rows in R3). Check both users fully before the first real batch.

| # | Do | Check |
|---|---|---|
| R1 | Run **01 - Preflight Check**. | 0 errors. Create any mail folder listed in `C:\BulkReg\audit\BulkReg_Preflight_<run>_mailfolders.txt` on **all 4** servers before going on. |
| R2 | Run **02 - Build Batch**. | `C:\BulkReg\batches\BATCH-<id>.csv` + `_summary.txt`. Nothing registered yet. Users without an Internet address are in `…_skipped_no_internet_address.csv` (picked up automatically once AD provides it). |
| R3 | **Review** `BATCH-<id>.csv` in Excel: names (`NotesName`, `FullNameAfter`), `HomeServer`, `MailFile`, policy. Set `Include=N` for anyone who must not be registered. Save as **CSV UTF-8**. | You would sign this list off |
| R4 | `DryRun=1`. Run **03 - Register Batch**, choose the reviewed file. | `BATCH-<id>_dryrun_<run>.csv`: every `Include=Y` row is `WOULD_REGISTER` |
| R5 | `bulkreg.cmd DryRun Off` | `DryRun=0` |
| R6 | Run **03 - Register Batch**, same file. Type the **batch ID** when asked (and the certifier password if asked). | `BATCH-<id>_results.csv`, batch `DONE`. If it stops (STOP.txt, hang, time-out): close Notes, reopen, run 03 again: it resumes |
| R7 | `bulkreg.cmd DryRun On` | `DryRun=1` |
| R8 | **Create the mail files** (needed because `MailFileDeferred=1`). Dry run: run **08 - Repair Missing Mail Files**, scope = path of `BATCH-<id>.csv`. | `*_mailrepair_DRYRUN_<run>.csv`: one `WOULD_CREATE` per registered user of the batch |
| R9 | `bulkreg.cmd DryRun Off`. Run **08** again, same scope, type `REPAIR`. Then `bulkreg.cmd DryRun On`. | `MAIL_CREATED` (or `CREATED_PENDING` while AdminP works) for every user. Until this is done, mail for these users cannot be delivered. `DryRun=1` again |
| R10 | Run **04 - Verify Registration and Vault**, choose the batch. | Every user `REGISTERED`, `IN_VAULT`, `MAILFILE_OK`. `REPLICAS_OK` may take until the next AdminP cycle: run 04 again later (N1) |
| R11 | Hand over the initial passwords from `C:\BulkReg\secure\` through your normal secure process, then `bulkreg.cmd PurgeSecrets`. | `secure\` empty for this batch |

**Next batch:** start again at R2 (R1 only if config or folders changed).

**Tips for large batches:** set `BatchSize=250` and `MailCreateMaxPerRun=250` in `bulkreg.ini`. Each run then ends by itself; close and reopen Notes between runs. This keeps the Notes client from running out of handles.

---

## N. End of day (10 min)

| # | Do | OK when |
|---|---|---|
| N1 | Run **04 - Verify** again for today's batches. | `REPLICAS_OK` for every user. Still missing after 24 h → Runbook 1 (D7) |
| N2 | `bulkreg.cmd Batches` | Today's batches `DONE`; nothing `OPEN` or `STOPPED HALF WAY` overnight unless planned |
| N3 | `bulkreg.ini`: `DryRun=1`. `C:\BulkReg\secure\` holds no handed-over passwords. | Both true |
| N4 | Note in the daily log / ticket: batch IDs, users registered, errors, open items. | Written |

---

## W. Weekly (read-only health check)

| # | Do | OK when |
|---|---|---|
| W1 | Run **Runbook 1, phase B (Check)**: mail lists from the 4 servers, 09 - Reconcile, cluster report. | `2_exceptions.csv` has no Critical or High rows; coverage 100 % on all 4 members; `_duplicates.csv` has no new `DO_NOT_REGISTER` rows |
| W2 | Anything not OK in W1 | Plan a change window and run **Runbook 1, phases C–E** |

---

## M. Monthly

| # | Do | OK when |
|---|---|---|
| M1 | **10 - Audit Log Maintenance**: with `DryRun=1` first (reports only), then `DryRun=0`, run again, type `PURGE`, then `DryRun=1`. Retention (`LogEntryRetentionDays`, `LogAuditRetentionDays`, `AuditFolderRetentionDays`) must be agreed with audit/compliance. | Old log documents exported to CSV, verified, then purged |
| M2 | `bulkreg.cmd IniCompare` after any kit update, and `bulkreg.cmd Versions`. | No missing keys, versions match `VERSION` |

---

## Quick fixes

| Symptom | Likely cause | Fix |
|---|---|---|
| 02 builds nothing | Users held by an open/stopped batch, duplicates, or no Internet address | `bulkreg.cmd Batches`; finish or close old batches (Runbook 1, D1). Then 13 dry run shows the reason per user |
| 03 stops mid-batch | `STOP.txt`, Notes hang, time-out | `bulkreg.cmd Unstop`, close and reopen Notes, run 03 on the same file: it resumes |
| 03 stops at a wrong name | Name in the batch file differs from the directory | Correct or exclude the row (`Include=N`), save, dry run again |
| 04 shows `REPLICAS_MISSING` after 24 h | AdminP backlog, disk or ACL on the DR server | `tell adminp process all` on that server; check Administration Requests; otherwise Runbook 1, D7 |
| 04 shows `NOT_IN_VAULT` | Policy or vault problem | **Do not run 03 again for the user.** Check the policy and the vault; escalate to the Domino owner |
| Notes very slow or hangs after hours | Long single client session | Close Notes completely, reopen, run again. Use smaller `BatchSize` / `MailCreateMaxPerRun` |
| Unexpected IDs, certificates, or a password/ID file outside its folder | Possible security incident | `bulkreg.cmd Stop`, do not fix it yourself, call the Domino / security owner |
