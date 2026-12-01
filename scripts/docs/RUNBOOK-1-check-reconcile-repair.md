# RUNBOOK 1: Check, reconcile and repair (in sequence)

Applies to BulkReg **4.7.0**. Environment: one mail cluster of 4 RHEL servers (DC1, DC2 = home servers; DR1, DR2 = replicas), agents run from the Windows Domino Administrator client.

Use this runbook when something is wrong or unknown: after a failed or stopped run, after a merge of machines, before an audit, or when the weekly check (Runbook 2, W1) shows gaps. For normal daily registration use **`RUNBOOK-2-daily-operations.md`**.

> **Status (2026-11-30):** all 4.7.0 code (including agents 12–15 and the 08/13 changes) compiles on Domino; it has **not yet run in production**. The cluster report script was tested on synthetic data only. Pilot every live step on 2–3 test users first.

**Golden rules**

1. **Always in this order:** Prepare → Check (read-only) → Decide → Repair (most severe first) → Verify. Do not skip ahead.
2. **`DryRun=1` all the time.** Switch to `DryRun=0` only for one live step, then straight back to `1`.
3. **Dry run first, read the plan, then live.** Every live agent asks you to type a word (`REMOVE`, `RECOVER`, `REPAIR`, the batch ID, `DELETEUSERS`). If the plan surprises you, stop.
4. **Never create a mail file while any cluster member is down.** Never delete a file that holds data without written sign-off.
5. **Do not update the code during a repair:** install a new kit (jump database, Runbook 2 section U) before phase A or after phase E.
6. **Stop cleanly:** `scripts\windows\bulkreg.cmd Stop` (creates `STOP.txt`). Suspected security incident: create `STOP.txt` and call the Domino / security owner. Do not fix it yourself.

**Every status, skip reason and setting used below is explained in the appendix (F) at the end of this runbook.**

---

## Overview

| Phase | Steps | Changes anything? | Time (rough) |
|---|---|---|---|
| **A. Prepare** | A1–A7 | No | 30 min |
| **B. Check** | B1–B7 | No | 1–2 h |
| **C. Decide** | C1–C3 | No | 30 min + approvals |
| **D. Repair** | D1–D9 | **Yes**, in a change window | depends on counts |
| **E. Verify and close** | E1–E5 | No | 1–2 h |

Record every count in the change ticket as you go (table in E4).

---

## A. Prepare (read-only)

| # | Do | Done when |
|---|---|---|
| A1 | Confirm **no BulkReg agent is running** on any machine (check the log database view *Runs by date*). | No run in state RUNNING |
| A2 | On the workstation: `scripts\windows\bulkreg.cmd Check` and `scripts\windows\bulkreg.cmd Unstop` (only if a `STOP.txt` from an earlier stop is no longer needed). | Check passes, no `STOP.txt` |
| A3 | Open the **live** `C:\BulkReg\config\bulkreg.ini` and confirm: `DryRun=1`; `MailClusterServers` = all **4** members (exact Domino names); `HomeServers` = the 2 DC servers only; `ServerOS=LINUX`; `ServerDataDir=/local/notesdata`; `MailTemplate` set; no `<PLACEHOLDER>`. | All confirmed |
| A4 | On a DC server console: `show cluster`. | All 4 members listed and reachable |
| A5 | **Backups:** `names.nsf` (fresh) and the folder `C:\BulkReg\`. | Backup IDs in the ticket |
| A6 | Copy `scripts/linux/bulkreg_list_mailfiles.sh` to each of the 4 RHEL servers, `chmod 755`. | Script on all 4 |
| A7 | **Code is current and audited:** `bulkreg.cmd Versions` (every line PASS) and the jump database **1. CHECK** (Runbook 2, U3): CHECK OK and *audit database: form and 8 views present*. If the kit is newer than `bulkreg.nsf`, finish Runbook 2 section U **before** starting this runbook, never in the middle of a repair. | Versions PASS, audit database usable |

---

## B. Check (read-only)

| # | Do | Output |
|---|---|---|
| B1 | Run **01 - Preflight Check**. | 0 environment errors. Fix any error before going on. |
| B2 | Run **11 - Batch Manager**, leave the action empty. For every batch that is **not** `DONE_COMPLETE`, run 11 again with `RECOVER <batch id>`. | `BATCH-…` report + `RECOVER_<id>_<run>.csv` per open/stopped batch |
| B3 | **On each RHEL server**, as the Domino OS user, all four within one hour:<br>`sudo -u notes ./bulkreg_list_mailfiles.sh /local/notesdata "<server name as in MailClusterServers>"`<br>Copy the 4 CSV files to `C:\BulkReg\maillists\`. | 4 × `maillist_<server>_<time>.csv`, ~5,000 files each |
| B4 | Run **09 - Reconcile** (expected-users prompt empty, or your master list). | `RECON_<run>_summary.txt`, `_all`, `_gaps`, `_duplicates`, `_duplicate_ids`, `_missing_mail`, `_orphan_mail` |
| B5 | Run the **cluster report** on the workstation (one line):<br>`powershell -ExecutionPolicy Bypass -File C:\BulkReg\kit\scripts\windows\BulkReg_ClusterReconcile.ps1 -ReconAll C:\BulkReg\reconcile\RECON_<run>_all.csv -MailListDir C:\BulkReg\maillists -DCServers "<DC1>,<DC2>" -DRServers "<DR1>,<DR2>"` | `CLUSTER_<time>\report.html`, `2_exceptions.csv`, `3_orphans.csv`, `4_server_summary.csv` |
| B6 | In `bulkreg.ini` set `RecoverCheckReplicas=1` (keep `DryRun=1`). Run **13 - Recover Users**. | `RECOVER_<run>_plan.csv` (replica-ID proof) |
| B7 | Read the **WARNINGS** in `report.html`. Old or missing list, or a whole server showing everything missing → fix the list (B3) and repeat B5. | Report trusted |

---

## C. Decide (read-only)

**C1. Sort every problem into one repair step.** Use this table; work top to bottom.

| Where you see it | Value | Goes to |
|---|---|---|
| 11 `RECOVER` | `NOT_REGISTERED`, batch `OPEN` / `STOPPED` / `DONE_INCOMPLETE` | **D1** |
| Cluster report / 13 plan | `MEMBER_UNREACHABLE`, `SERVER_UNREACHABLE` | **D2** (fix first, then re-run B) |
| Cluster report | `NO_MAIL_ITEM` | **D3** |
| Cluster report / 13 plan | `HOME_MISSING_COPY_ELSEWHERE` | **D3** |
| 09 `_duplicates.csv` | `DO_NOT_REGISTER` | **D4** |
| 09 `_duplicates.csv` / `_duplicate_ids.csv` | `REVIEW`, `IDFILE_*`, `VAULT_UNREGISTERED` | **D4** (manual, Domino owner) |
| Cluster report | `HOME_SHELL` | **D5** |
| Cluster report / 13 plan | `MISSING_EVERYWHERE`, `CREATE_MAIL` | **D6** |
| Cluster report / 13 plan | `NO_DR_COPY`, `REPLICA_MISSING`, `REQUEST_REPLICAS` | **D7** |
| Cluster report | `REPLICA_SIZE_DRIFT` | **D7** (wait one replication cycle first) |
| 09 `_gaps.csv` / 13 plan | not registered, ready for 02 | **D8** |
| You decide the user must go | failed, unwanted, unregistered | **D9** (optional) |
| `3_orphans.csv` | file nobody owns | **D9** (optional) |
| Duplicate ID files, two IDs in the vault, users who cannot use their ID | (09 does not see these) | **D10** |

**C2. Stop and escalate** if any of these is true:
- Agent 13's plan and the cluster report disagree for the same user.
- More than a handful of users are `HOME_MISSING_COPY_ELSEWHERE` or `MISSING_EVERYWHERE` with previous mail (data loss: raise a **restore from backup** ticket before creating empty files).
- Vault inconsistencies across many users, unexpected IDs or certificates.

**C3. Get approvals** in the ticket: change window for D; business owner sign-off for D4 (removals) and D9 (deletions), with name and date.

---

## D. Repair (change window, most severe first)

Before each live step: `DryRun=0`. After it: `DryRun=1` (`bulkreg.cmd DryRun Off` / `DryRun On`). If Notes slows down or hangs, close it completely, reopen, and run the same agent again: every agent resumes.

### D1. Close or resume stuck batches (agent 11)
Open or stopped batches block 02, 12 and 14 for their users.
1. For each batch from B2, choose one action in **11 - Batch Manager**:
   - `RESUME <id>` → then run **03 - Register Batch** on that batch (registered users are skipped), **or**
   - `REMAINDER <id>` → writes a new batch with only the unregistered rows; review it and register it in D8, **or**
   - `CLOSE <id>` → marks it done without registering the rest (users become free for 02).
2. Type `YES` when asked.
3. Check: 11 (empty action) shows no `OPEN` or `STOPPED` batch you did not intend.

### D2. Bring every cluster member back
1. `show cluster` on a DC console. Restart or fix any member that does not answer.
2. **Do not run 08 or 13 live until all four answer.** Then repeat B3–B6 so the plan reflects the healthy cluster.

### D3. Manual fixes (one user at a time, Domino Administrator)
**`NO_MAIL_ITEM`:**
1. Decide the correct home server and path (`mail<N>/<shortname>.nsf`).
2. Set `MailServer` and `MailFile` in the Person document.
3. The user is then handled by D6.

**`HOME_MISSING_COPY_ELSEWHERE`** (home copy gone, another member still has it, see `CopyFoundOn`). Do this **before** D6, so 08/13 never create an empty file over a lost one:
1. Open the surviving copy; confirm it is the user's (title, ACL, recent mail).
2. On the home server, Files tab: confirm the path is really empty.
3. Files tab on the surviving server → select the database → **Database > Create Replica(s)** → home server, **same path**, copy ACL. (Or point `MailServer` at the surviving member if it should become home.)
4. Wait for the replica to finish; check its size.

### D4. Duplicates (agent 12)
1. `bulkreg.ini`: `DuplicateDeleteMethod=ADMINP`, `DuplicateMustMatch=name,short,inet,first,last`, `DuplicateMaxDelete=25`.
2. `DryRun=1`, run **12 - Remove Duplicates**, input `RECON_<run>_duplicates.csv`. Read `DEDUP_DRYRUN_<run>.csv`.
3. Business owner approves the `WOULD_REMOVE` rows (C3).
4. `DryRun=0`, run 12, type `REMOVE`. `DryRun=1`.
5. Repeat 2–4 until no `WOULD_REMOVE` is left (25 per run).
6. `SKIP_*` rows and `REVIEW` / `IDFILE_*` rows: manual decision by the Domino owner (see F3).
7. Wait for AdminP (Administration Requests database), then run **09 - Reconcile** again.

### D5. Cut-off mail files (`HOME_SHELL`)
1. Make sure the file is not still being copied (size growing, AdminP request pending).
2. If another member holds a full copy (`_MB` columns), treat it as D3 `HOME_MISSING_COPY_ELSEWHERE`. Do not replace.
3. Otherwise set `RepairRemoveEmptyShells=1` for the D6 run (only files with no data in BulkReg mail folders are replaced). Set it back to `0` after D6.

### D6. Create missing mail files (agent 13)
Precondition: D2 done (all 4 members up), D3 done, `MailTemplate` set.
1. `DryRun=1`, `RecoverCheckReplicas=1`, run **13 - Recover Users**. Read `RECOVER_<run>_plan.csv`. `Include=Y` rows will be fixed; `MANUAL` rows go back to C1.
2. **Pilot:** add `RecoverMaxCreates=10`, `DryRun=0`, run 13, type `RECOVER`. Open 2–3 of the new mail files (title, ACL, owner).
3. Remove `RecoverMaxCreates`. Run 13 live again. It stops by itself after 250 files or 60 minutes: **close Notes, reopen, run 13 again** until it says nothing to do.
4. `DryRun=1`.

### D7. Missing replicas on DC/DR members
1. Agent 13 in D6 already requested them (`RecoverCheckReplicas=1`). If you skipped D6: `DryRun=1` run 13 → plan shows `REQUEST_REPLICAS` → `DryRun=0`, run 13, type `RECOVER` → `DryRun=1`.
2. On each receiving server console: `tell adminp process all`.
3. Watch the Administration Requests database for errors (disk space, ACL).
4. `REPLICA_SIZE_DRIFT` only: wait one replication cycle; if still there, `replicate <server> <path>` from the console. Escalate after 24 h.

### D8. Register users still not registered
Follow **Runbook 2, steps R1–R11** (01 → 02 → review → 03 dry → 03 live → 08 dry → 08 live → 04 → passwords) for the users 13 reported as ready for 02, and for `REMAINDER` batches from D1.

### D9. Optional: delete failed users and orphan files
Only with written business-owner approval and a fresh `names.nsf` backup. (Registered users who left the company are not handled here: that is agent 15, Runbook 2 W3.)
- **Failed, unregistered users:** agent **14 - Delete Users**:
  1. Build a CSV with columns `NoteID`, `Include`; `Y` only on the rows to delete (an edited `_gaps.csv` or plan file works).
  2. `DryRun=1`, run 14. Read `DELETE_DRYRUN_<run>.csv`: `WOULD_DELETE` or `SKIP_*` (F4).
  3. Business owner approves the `WOULD_DELETE` rows. Back up `names.nsf`.
  4. `DryRun=0`, `DeleteUserMaxPerRun=5`, run 14, type `DELETEUSERS`. `DryRun=1`.
  5. Check the Administration Requests database, then run 09. Repeat for the rest; set `DeleteUserMaxPerRun=25` again at the end.
  Agent 14 never deletes registered users, ID files or vault entries. A deleted Person document can only come back from its DXL snapshot (`<PasswordDir>\DELETE_<run>\`) or the `names.nsf` backup.
- **Orphan files** (`3_orphans.csv`): under 1 MB → delete through AdminP after approval. With data → find the owner first (title, ACL, last modified). An orphan listed on several members (`AlsoOn`) is one replica set: handle it once.

---

### D10. Duplicate or broken Notes IDs (agent 16)
09 cannot see these: it groups ID files by NoteID (which differs between replicas and after DirSync recreates a Person document) and cannot count IDs in the vault. Agent 16 can. **Never recreate a user before step 3 has put them in the right category.**

1. **AD export (read-only).** On a machine with the AD PowerShell module, export the users with **the same filter as your Directory Assistance / DirSync rule** (here `*ops` on `sAMAccountName`; change the attribute if your rule uses another one):
   ```
   Import-Module ActiveDirectory
   Get-ADUser -LDAPFilter "(&(objectCategory=person)(objectClass=user)(sAMAccountName=*ops))" -Properties mail | Select-Object sAMAccountName, mail, Enabled, ObjectGUID, DistinguishedName | Export-Csv C:\BulkReg\reconcile\AD_ops_users.csv -NoTypeInformation -Encoding UTF8
   ```
   Put the path in `IdInvADList`, or give it when agent 16 asks. The file holds names and addresses: keep it in `C:\BulkReg\reconcile` and delete it when done.
2. **Inventory (read-only).** If ID files exist in other folders (for example the `ids` folder copied from a second machine), list them in `IdInvExtraDirs`. `VaultServer` must be set. Run **BulkReg 3. Check and repair > 16 - ID Inventory**. Output: `IDINV_<run>.csv` and `_summary.txt` in `C:\BulkReg\reconcile\`. Filter on `Category` (F8).
3. **Decide per user, least destructive first, AD first:** a user who is `NOT_IN_AD` or `AD_DISABLED` is never repaired. The right ID is the one named like the Person document (`RegisteredName`); every other ID is a leftover.

   | Category | Do | Recreate? |
   |---|---|---|
   | `EXTRA_ID_FILE` | Keep the ID in the vault / the one handed out (normally the file with this NoteID, `IdFileOfThisNoteID=Y`); move the others to a restricted archive folder | No |
   | `SECOND_VAULT_ID` | The vault administrator marks the other ID(s) (`OtherNamesInVault`) inactive or removes them, after checking nobody uses them | No |
   | `REGISTERED_ID_NOT_IN_VAULT` | Get the existing ID into the vault: the user logs in once with it (the vault policy uploads it) or the vault administrator imports it | No |
   | User cannot open a working ID (password lost, damaged file), category `OK` | Recover from the vault: password reset / ID download through your vault recovery process | No |
   | `UNREGISTERED_WITH_ID` | Archive the ID file(s), the vault administrator removes the vault ID; then 02/03 register normally (D8) | New registration |
   | `MULTIPLE_PERSON_DOCS` | One person twice: 09 `_duplicates.csv` and D4 (agent 12). Two people with one short name: fix the short name in AD first | Not yet |
   | `ORPHAN_ID_FILE` | Check the registration log; archive after review, never hand it out | No |
   | `REGISTERED_NO_ID` | Step 4 | **Yes** |
   | `NOT_IN_AD`, `AD_DISABLED` | Confirm with the AD owner. A leaver is handled by agent 15 (registered) or 14 (unregistered); nothing is repaired | **Never** |

4. **Recreate (only `REGISTERED_NO_ID`, written approval, `names.nsf` and mail backup):**
   1. Search other machines and backups for the ID file first. Note the user's `MailServer` and `MailFile`.
   2. Domino Administrator: delete the user through AdminP, **keep the mail file**, and handle the vault ID as your vault owner decides (mark inactive). Agent 14 cannot do this: it deletes only unregistered users.
   3. Wait for AdminP, then for DirSync to recreate the Person document (unregistered, with `objectGUID`).
   4. Runbook 2 R2–R11: in the batch file set this user's `MailFile` to the **old** path, so he gets his existing mail back (not `smith2.nsf`). Register (03), create/verify (08, 04).
5. Run 16 again: every handled user is `OK`.

**Suspected incident:** an ID in the vault or on disk that no administrator or batch created: stop (`bulkreg.cmd Stop`) and call the Domino / security owner before deleting anything.

## E. Verify and close (read-only)

| # | Do | Pass when |
|---|---|---|
| E1 | Repeat **B3, B4, B5** (fresh lists on all 4 servers, 09, cluster report). | `2_exceptions.csv` has **no Critical or High rows**; coverage **100 %** on all 4 members (agreed exceptions excepted) |
| E2 | `DryRun=1`, run **13 - Recover Users**. | "Nothing for this agent to do" |
| E3 | Run **04 - Verify Registration and Vault** for every batch touched in D1/D8. | `REGISTERED`, `IN_VAULT`, `MAILFILE_OK`, `REPLICAS_OK` |
| E4 | Fill the ticket: | see table below |
| E5 | Reset `bulkreg.ini`: `DryRun=1`, `RecoverCheckReplicas=0`, `RepairRemoveEmptyShells=0`, remove `RecoverMaxCreates` if you added it, `DeleteUserMaxPerRun=25`. `bulkreg.cmd Unstop`. Delete the mail lists from the RHEL working directories. | ini back to normal |

**Ticket record (E4):**

| Count | Before (B) | After (E) |
|---|---|---|
| Registered users (09) | | |
| Not registered (09 `_gaps`) | | |
| Duplicates `DO_NOT_REGISTER` | | |
| Coverage DC1 / DC2 / DR1 / DR2 (%) | | |
| Critical / High exceptions | | |
| Orphans | | |
| Open or stopped batches | | |

Keep as evidence in `C:\BulkReg\reconcile\` (restricted): the final `CLUSTER_<time>` folder, the 13 plan, the 12/14 dry-run and live CSVs, the approvals. These files hold user names: do not e-mail them outside the admin team.

---

## F. Appendix: reference

### F1. Cluster report statuses (`2_exceptions.csv`)

| Status | Severity | Meaning | Repair step |
|---|---|---|---|
| `NO_MAIL_ITEM` | Critical | Registered, but the Person document has no MailServer / MailFile | D3 |
| `MISSING_EVERYWHERE` | Critical | No copy on any of the 4 members. If the user had mail before, raise a restore-from-backup ticket first: a new file is empty | D6 |
| `HOME_MISSING_COPY_ELSEWHERE` | Critical | Home server has no copy, another member does (`CopyFoundOn`) | D3 (never D6) |
| `HOME_SHELL` | High | Home copy is under 1 MB (cut off or empty) | D5 |
| `NO_DR_COPY` | High | Home is fine, neither DR member has a copy: no mail if the DC is lost | D7 |
| `REPLICA_MISSING` | Medium | Home is fine, some members have no copy | D7 |
| `REPLICA_SIZE_DRIFT` | Low | A member copy is under 50 % of the home size | D7 (wait one cycle) |
| `HOME_NOT_IN_CLUSTER` | Info | Home server is not one of the 4 members | Expected only for users homed elsewhere; otherwise fix `HomeServers` / mapping |
| `UNVERIFIED` | Info | A member had no mail list | Collect the list (B3), run B5 again |

The report proves that a **path** exists, not that it is a replica. Agent 13 (`RecoverCheckReplicas=1`) proves it by replica ID. Paths are compared case-insensitively; RHEL is case-sensitive, so 13 is the final word.

**Report output** (`C:\BulkReg\reconcile\CLUSTER_<time>\`): `report.html` (summary), `1_matrix.csv` (every user × 4 members), `2_exceptions.csv` (work list), `3_orphans.csv` (files nobody owns), `4_server_summary.csv` (coverage per member). Options: `-ShellMaxBytes` (1 MB), `-SizeDriftPct` (50), `-MaxListAgeHours` (24).

### F2. Agent 13 (Recover Users) plan states

| State / action | Meaning | What happens |
|---|---|---|
| Duplicate, `REMOVE` | Unregistered full duplicate of a registered user | Removed after a snapshot (max `DuplicateMaxDelete` per run). Do D4 first to keep the approval step explicit |
| `CREATE_MAIL` | Registered, mail file missing on every member | Created (D6) |
| `REPLACE_SHELL` | Tiny cut-off file in a BulkReg mail folder | Replaced only with `RepairRemoveEmptyShells=1` (D5) |
| `REQUEST_REPLICAS` | Replica missing on a member | AdminP Create Replica requested (D7) |
| Stale batch, `CLOSE` | User held back by an open/stopped batch older than 24 h | Batch closed so 02 builds the user |
| Ready for 02 | Not registered, nothing holds it back | Register in D8 |
| `HOME_MISSING_COPY_ELSEWHERE` / `MANUAL` | Home copy gone, another member has it | Nothing created: D3 |
| `MEMBER_UNREACHABLE` / `MANUAL` | Home copy gone and a member does not answer | Nothing created: D2, then run 13 again |
| `SERVER_UNREACHABLE` / `MANUAL` | Home server does not answer | Fix the server, run again |
| Other `MANUAL` | No mail item, file with data but no design, recent open batch, no Internet address, doubtful duplicate | Reason is in the plan; a person decides |

Agent 13 works in short sessions: it stops after `RecoverMaxCreates` (250) files or `RecoverMaxMinutes` (60). Close Notes completely, reopen, run again: it continues where it stopped. It also stops itself when creates are slow (busy server, backup, antivirus). Timings per file: `RECOVER_<run>_timing.csv`.

### F3. Duplicates (09 and agent 12)

| File / value | Meaning | Action |
|---|---|---|
| `_duplicates.csv` `KEEP` | The registered user with a mail file | Stays |
| `_duplicates.csv` `DO_NOT_REGISTER` | Unregistered duplicate | Agent 12 can remove it (D4) |
| `_duplicates.csv` `REVIEW` | Second **registered** identity | Manual AdminP decision by the Domino owner; 12 never touches it |
| `_duplicate_ids.csv` `IDFILE_MULTIPLE` | Several ID files for one user | Keep the one in the vault / handed out; archive the others by hand |
| `_duplicate_ids.csv` `IDFILE_UNREGISTERED`, `VAULT_UNREGISTERED` | ID or vault entry without a registered user | Do not register again; check the log and the vault first |

| Agent 12 skip | Meaning |
|---|---|
| `SKIP_NOT_FULL_DUPLICATE` | A field differs from the keeper: review by hand |
| `SKIP_NEEDS_DIRECT`, `SKIP_AMBIGUOUS_NAME` | Flat or shared name, AdminP by name is unsafe: decide on `DuplicateDeleteMethod=DIRECT` after review |
| `SKIP_IN_OPEN_BATCH` | Finish or close the batch first (D1) |
| `SKIP_KEEPER_MAIL_MISSING` | Repair the keeper's mail file first (D6), then run 12 again |

Snapshots of removed documents: `<PasswordDir>\DEDUP_<run>\`. This folder can hold password hashes: keep it restricted.

### F4. Agent 14 (Delete Users) skip reasons

| Skip | Meaning |
|---|---|
| `SKIP_REGISTERED` | Has a certificate: never deleted by 14 |
| `SKIP_IN_OPEN_BATCH` | Finish or close the batch first (D1) |
| `SKIP_HAS_IDFILE` | An ID file exists: check the registration log and the vault |
| `SKIP_ALREADY_REQUESTED` | Already sent to AdminP (`DELETE_requested.txt`) |
| `SKIP_NEEDS_HIERARCHICAL_NAME`, `SKIP_AMBIGUOUS_NAME` | AdminP by name is unsafe: review by hand (duplicates of a registered user go to 12) |
| `SKIP_MAIL_SHARED` | Another Person document uses the same mail path |
| `SKIP_MAIL_HAS_DATA` | Mail file holds more than `DeleteUserMailMaxDocs` documents |
| `SKIP_MAIL_NOT_CHECKED` | The mail file could not be opened |

### F5. Agent 11 (Batch Manager) states and actions

| State (`RECOVER <id>`) | Action |
|---|---|
| `NOT_REGISTERED` | Run 03 again (resumes), or `REMAINDER <id>` and register the new batch |
| `REGISTERED_NO_RESULT` | Password is in `secure\`; then 08 and 04 for that user |
| `NO_MAIL` | D6 |
| `NOT_IN_VAULT` | Vault or policy problem: never run 03 again for this user; escalate |
| `DUPLICATE` | D4 |
| `GONE`, `OK` | Nothing |

### F7. Agent 15 (Deprovision AD Leavers) plan and results

| Value | Meaning | Action |
|---|---|---|
| `DISABLE` / `DISABLED` | Registered user whose AD account is gone: added to the deny group and marked | None; deleted after the grace period |
| `WAIT` | Disabled, grace period still running (days left in the reason) | None |
| `DELETE` / `ADMINP_REQUESTED` | Disabled for `DeprovGraceDays` and still gone from AD: AdminP Delete User sent | Check the Administration Requests database |
| `PENDING_ADMINP` | Request already sent, Person document still there | If it stays for days: check the request for errors |
| `REINSTATE` / `REINSTATED` | Back in AD during the grace period: removed from the deny group, marks removed | None |
| `BLOCKED_*` | Mass-change brake: too many users at once; nothing changed | Runbook 2 W3.3 |
| `MANUAL_RECONNECTED` | Back in AD, `DeprovAutoReinstate=0` | Remove the name from the deny group and `BRDeprovState` by hand |
| `MANUAL_RECONNECTED_AFTER_DELETE` | Back in AD **after** the delete request | If the user must stay: delete the request in the Administration Requests database now |
| `SKIP_HOLD` | Marked DISABLED but someone removed the name from the deny group | Put it back to continue, or remove `BRDeprovState` to start again |
| `SKIP_PROTECTED` | Member of `DeprovProtectGroup`, or the operator | Never touched |
| `MANUAL_PROTECTED_DISABLED` | Disabled earlier, then added to `DeprovProtectGroup` | Remove the name from the deny group and `BRDeprovState` by hand |
| `SKIP_NO_BULKREG_RECORD` | Not registered by 03 (no `BATCH-*_results.csv` row): may be a Domino-native account | Decide by hand; never automatic |
| `FAILED_CONFLICT` | Group or Person document was edited by someone else at the same time | Run again |
| `FAILED_SAVE_BLOCKED_UNMARKED` | In the deny group but not marked, and the rollback failed | Remove the name from the deny group by hand |
| `ADMINP_REQUESTED_UNRECORDED` | Request **was sent**, Person document not marked | Nothing; `DEPROV_requested.txt` prevents a second request |
| `FAILED_REQUEST_UNCERTAIN` | AdminP raised an error: a request **may** exist | Check the Administration Requests database. Only if there is none, add the `CANCELLED` line the reason shows to `DEPROV_requested.txt`; until then the user stays `PENDING_ADMINP` |
| `MANUAL_DISABLED_NO_RECORD` | Disabled earlier, BulkReg registration record no longer found | Restore the `BATCH-*_results.csv` file, or lift the block by hand |
| `SKIP_AMBIGUOUS_NAME`, `SKIP_NEEDS_HIERARCHICAL_NAME` | AdminP works by name: another person could be hit | Review by hand |
| `SKIP_MAIL_SHARED`, `SKIP_MAIL_NOT_CHECKED` | Another Person document uses the same mail path, or it could not be checked | Decide by hand; nothing is deleted |
| `SKIP_NOT_REGISTERED` | No certificate | Agent 14 (D9) |
| `CHANGED_*` | State changed between plan and change | Run again |

### F8. Agent 16 (ID Inventory) categories

| Category | Severity | Meaning |
|---|---|---|
| `OK` | OK | Registered, in the vault, at most one ID file (the one with its NoteID) |
| `EXTRA_ID_FILE` | MEDIUM | More ID files than the one of this Person document (often other NoteIDs from another replica or an earlier run) |
| `SECOND_VAULT_ID` | HIGH | Another name of this person (another hierarchical FullName value) is in the vault. Reported before the not-in-vault cases: even when the registered name itself is not in the vault, this is never a recreate case |
| `REGISTERED_ID_NOT_IN_VAULT` | HIGH | Registered, not in the vault, but an ID file exists |
| `REGISTERED_NO_ID` | CRITICAL | Registered, not in the vault and no ID file: the only case for a real recreate |
| `UNREGISTERED_WITH_ID` | HIGH | Not registered, but an ID file or a vault ID exists, also under the document's own name (03 skips this user on purpose) |
| `MULTIPLE_PERSON_DOCS` | HIGH | Several Person documents share the short name |
| `ORPHAN_ID_FILE` | MEDIUM | An ID file whose short name matches no Person document |
| `VAULT_NOT_CHECKED` | INFO | The vault could not be asked (`VaultServer` empty, `IdInvCheckVault=0`, or a flat registered name) |
| `UNREGISTERED` | INFO | Not registered, no ID anywhere: normal for users still to be registered |
| `NOT_IN_AD` | HIGH / INFO | Not in the AD export (left AD, or outside the filter): never repair, register or recreate. `IdCategory` shows what the ID check found |
| `AD_DISABLED` | HIGH | The AD account is disabled: clarify with the AD owner before any repair |
| `AD_NOT_IN_DOMINO` | INFO | In the AD export but no Person document: DirSync has not synced the user (yet), or its filter differs from the export |

With an AD export, every Person document is matched by `objectGUID`, else `sAMAccountName` = short name, else mail = Internet address (column `ADMatchedBy`). If AD and DirSync write `objectGUID` differently, the match falls back to the short name and the mail address.

ID files are grouped by the short name in their name (`<shortname>_<NoteID>.id`, run suffix removed; `FirstName_LastName` for a user without a short name). A folder listed twice is read once. A file without a NoteID suffix whose name ends in a hexadecimal-looking part (e.g. `sgt_abc.id`) can be grouped under the shorter name: check `ORPHAN_ID_FILE` rows by hand.

### F6. Settings used in this runbook (`bulkreg.ini`)

| Key | Normal | During repair |
|---|---|---|
| `DryRun` | `1` | `0` only for one live step |
| `RecoverCheckReplicas` | `0` | `1` from B6 to E2 |
| `RecoverMaxCreates` | not set (built-in 250) | `10` for the D6 pilot |
| `RepairRemoveEmptyShells` | `0` | `1` only for D5/D6 when `HOME_SHELL` rows were checked |
| `DuplicateMaxDelete` | `25` | `25` |
| `DeleteUserMaxPerRun` | `25` | `5` for the first D9 run |
| `MailClusterServers` | all 4 members | unchanged |
| `ShortNameUnique` | `SUFFIX` | unchanged (a different person with the same short name gets `{short}{n}`; the same person stays a duplicate) |
