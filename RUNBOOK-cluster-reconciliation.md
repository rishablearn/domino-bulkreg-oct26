# RUNBOOK: Mail cluster reconciliation (2 DC + 2 DR)

Applies to BulkReg **4.6.0**. Written 2026-11-28 from a code review of the kit. **Nothing here has been run against the production Domino cluster yet.** The new report script was tested only on synthetic data. Every count you act on must come from your own run.

**Goal:** prove that every registered user's mail file exists on **all four** cluster members (DC1, DC2, DR1, DR2). List every gap and every file nobody owns. Fix each one with the least risky tool, then re-run until the report is clean.

---

## 1. What already exists (use these first)

| Tool | What it checks for the cluster | Limit |
|---|---|---|
| **Agent 09 - Reconcile** (`BR_RunReconcile`) | Directory vs **home server**: missing users, missing/incomplete mail files, orphans, duplicates → `RECON_<run>_*.csv` | Does **not** check replicas on the other 3 members. A file at the same path on a member is treated as referenced, whether or not it is a real replica. |
| **Agent 04 - Verify** | Per **batch**: `REPLICAS_OK n/n` or `REPLICAS_MISSING` by **replica ID** (`BR_CheckReplicas`) | Only one batch at a time. No DC/DR view. |
| **Agent 13 - Recover Users** with `RecoverCheckReplicas=1` | Per **user**, every user: replica ID check on every member; `REPLICAS_MISSING → REQUEST_REPLICAS` (AdminP Create Replica). DryRun gives `RECOVER_<run>_plan.csv`. | `RecoverCheckReplicas=0` by default, so it is **off** unless you switch it on. Slow: one remote open per user per member. |
| **Listing scripts** `scripts/linux/bulkreg_list_mailfiles.sh`, `scripts/windows/BulkReg_ListMailFiles.ps1` | File list per server (path, size, time), read-only | Lists files only, with no replica IDs. |
| **NEW: `scripts/windows/BulkReg_ClusterReconcile.ps1`** | One **user × 4-server matrix** with DC/DR copy counts, status, severity and remediation; orphans per member; coverage per member; HTML report | Offline, from agent 09 + the 4 lists. It proves a **path** exists, not that it is a replica, so confirm with agent 13 before acting. |

**Bottom line:** the repair tools exist (08, 13, AdminP). The missing piece was **one consolidated cross-cluster report**. That is what the new script adds. It changes nothing.

---

## 2. Findings from the application review

Source: code reading only, not compiled or run.

| # | Severity | Finding | Evidence | Action |
|---|---|---|---|---|
| F1 | **Critical** | Agents **08** and **13** check only the **home server** before they create a mail file. Agent 03 checks every member (`BR_MailFileExistsAny`). If the home copy is lost but a DR replica survives, 08/13 create a **new, unrelated database** with a new replica ID at the same path. The replica request to the other members then fails because a file already exists there. The result is split mail: the user's existing mail stays on DR and is no longer in sync. | `lotusscript/BulkRegAgents.lss:2003` (08), `lotusscript/BulkRegRecover.lss:739` (13), versus `BulkRegAgents.lss:1148` (03) | **Code fix is now in (4.6.1 DRAFT, 2026-11-28, not compiled or run against Domino):** when the home copy is missing, `BRR_Classify` and `BRR_CreateOne` (13) and `BR_RepairOne` (08) check every cluster member with `BR_MailFileExistsAny`. 13 plans such users as `HOME_MISSING_COPY_ELSEWHERE` / `MANUAL` with the member in Detail; 08 audits `SKIPPED` with the member name. Neither creates the file. See `CHANGELOG.md` 4.6.1. **Keep the procedural control until that build is deployed and piloted:** never run 08/13 for rows the report marks `HOME_MISSING_COPY_ELSEWHERE` (use R3). Even after the fix, run 08/13 only while all cluster members answer: an unreachable member counts as "no copy". |
| F2 | High | Agent 09 reports `OK` once the home copy exists. Missing DR replicas never appear in any 09 file. | `BR_RunReconcile`: only `srv` (home) is checked; replica paths are only marked "referenced" | Use the new script for coverage. Use agent 13 with `RecoverCheckReplicas=1` for replica ID proof. |
| F3 | Medium | The template `config/bulkreg.ini` has `MailClusterServers=` (empty) and `RecoverCheckReplicas=0`. If the live ini on the BulkReg machine is the same, **03 requests no replicas** and 13 never checks them. | `config/bulkreg.ini` | Check the **live** ini (step R0). For a 4-member cluster it must list all 4. |
| F4 | Low | `BR_CheckReplicas` counts a replica at a **different path** as OK and only writes a WARN to the log. | `lotusscript/BulkRegCommon.lss:1097` | Search the 04/13 debug log for `is at a different path`. The new script shows such a file as missing at the expected path and as an orphan elsewhere. |
| F5 | Low | AdminP Create Replica fails when a **non-replica** file already sits at the destination path. 13 reports `FAILED` and does not repair it. | Domino behaviour + `BR_RequestReplicas` | Handle manually (R3 / R6). |
| F6 | Low | Documentation drift: the README says the Admin Guide is 4.4.0. The README text says `MailFileNaming=LASTNAME`; the template uses `SHORTNAME`. | `README.md`, `config/bulkreg.ini` | Tidy up in the next release. No operational impact. |

---

## 3. Procedure

### R0 - Prerequisites (once, about 15 min)

1. On the BulkReg machine, open the **live** `C:\BulkReg\config\bulkreg.ini` and confirm:
   - `MailClusterServers=<DC1>,<DC2>,<DR1>,<DR2>` lists all four members, with exactly the names Domino uses.
   - `HomeServers` lists only the members that should hold home mail files (normally the two DC servers).
   - `DryRun=1`.
2. On a DC server console, run `show cluster` and confirm that all four members are in the cluster and reachable.
3. Agree a **change window** for the remediation steps (R3–R6). The report itself (R1–R2) is read-only and can run at any time.

### R1 - Collect (read-only; do all of it within one hour)

1. **On each of the 4 mail servers**, as the Domino OS user:
   ```bash
   ./bulkreg_list_mailfiles.sh /local/notesdata "DominoADMail/Demo"
   ```
   Windows servers:
   ```bash
   powershell -ExecutionPolicy Bypass -File BulkReg_ListMailFiles.ps1 -DataDir D:\Domino\Data -Server "DominoADMailDR1/Demo"
   ```
   Use the server name **exactly as in `MailClusterServers`**. Copy the 4 CSVs to `C:\BulkReg\maillists\` on the BulkReg machine.
2. In bulkreg.nsf, run **09 - Reconcile** (leave the expected-users prompt empty, or give your master list). Note the path of `RECON_<run>_all.csv`.

### R2 - Run the cross-cluster report (read-only, minutes)

```bash
powershell -ExecutionPolicy Bypass -File C:\BulkReg\kit\scripts\windows\BulkReg_ClusterReconcile.ps1 -ReconAll C:\BulkReg\reconcile\RECON_<run>_all.csv -MailListDir C:\BulkReg\maillists -DCServers "DominoADMail/Demo,DominoADMail2/Demo" -DRServers "DominoADMailDR1/Demo,DominoADMailDR2/Demo"
```

Output goes to `C:\BulkReg\reconcile\CLUSTER_<time>\`:

| File | Use |
|---|---|
| `report.html` | Management view: KPIs, coverage per member, counts per status with remediation, first 500 exceptions |
| `1_matrix.csv` | Every registered user: Y/N/? and MB on DC1, DC2, DR1, DR2; `CopiesDC`, `CopiesDR`; `Status`; `AllIssues`; `MissingOn`; `CopyFoundOn`; `Remediation` |
| `2_exceptions.csv` | The work list: every row that is not `OK`. Filter on `Status`. |
| `3_orphans.csv` | Files in `mail1..mailN` on a member that no Person document uses |
| `4_server_summary.csv` | Per member: list used and its age, expected, present, missing, shells, orphans, coverage % |

Check the **WARNINGS** block first. A missing or old list, or lists written hours apart, makes the result unreliable. Fix that and run again.

Optional thresholds: `-ShellMaxBytes` (default 1 MB, same as agent 13), `-SizeDriftPct` (default 50), `-MaxListAgeHours` (default 24), `-OrphanFolderPattern '^mail\d*$'` (also scans the old `mail` folder).

### R3 - Remediate, most severe first

Fix rows in the order below. **Always run agent 13 with `DryRun=1, RecoverCheckReplicas=1` first.** Its plan confirms by **replica ID** what the file lists can only suggest. Stop and escalate if 13 disagrees with the report.

| Status | Sev. | Meaning | Remediation (exact path) |
|---|---|---|---|
| `NO_MAIL_ITEM` | Critical | Registered, but the Person document has no MailServer/MailFile | Manual: confirm the right server and path, set both items in the Person document, then 08 for that user (scope file `RECON_<run>_gaps.csv`). |
| `MISSING_EVERYWHERE` | Critical | No copy on any of the 4 members | Agent 13: `DryRun=1` → review the `CREATE_MAIL` row → pilot `RecoverMaxCreates=10`, `DryRun=0`, type `RECOVER` → run again with `RecoverCheckReplicas=1` to request replicas. If the user had mail before, raise a **restore from backup** ticket first: a new file is empty. |
| `HOME_MISSING_COPY_ELSEWHERE` | Critical | Home server has no copy, but a DC/DR member does (`CopyFoundOn`) | **Do NOT run 08/13 for these users (F1).** 1) Open the surviving copy and confirm it is the user's (title, ACL, recent mail). 2) Confirm the home path is really empty (Admin client > Files tab on the home server). A list the ID could not fully read is not proof. 3) Admin client > Files > select the db on the surviving server > **Database > Create Replica(s)** → home server, **same path**, copy ACL. Or point MailServer at the surviving member if it should become home. 4) Re-run 13 `DryRun=1, RecoverCheckReplicas=1` and request the remaining replicas. |
| `HOME_SHELL` | High | Home copy is under 1 MB (cut-off or empty) | 1) Check it is not still being copied (size growing, AdminP request pending). 2) If a member holds a full copy (`_MB` columns), treat it like R3 above and do not replace. 3) Otherwise run agent 13 with `RepairRemoveEmptyShells=1` (it only replaces files with no data inside BulkReg folders), then request replicas. |
| `NO_DR_COPY` | High | Home is fine; **neither** DR member has a copy. The user loses mail if the DC fails. | Agent 13 with `RecoverCheckReplicas=1`: `DryRun=1` → plan shows `REQUEST_REPLICAS` → `DryRun=0`. On the DR consoles, `tell adminp process all` and watch the Admin Requests database for failures (a disk-space or ACL error on DR is common). Re-run R1–R2 after AdminP has run. |
| `REPLICA_MISSING` | Medium | Home is fine; one or more (but not all DR) members have no copy | As `NO_DR_COPY`. For one batch only, agent 04 also requests and verifies. |
| `REPLICA_SIZE_DRIFT` | Low | A member copy is less than 50 % of the home size | Usually replication is behind or an initial copy was interrupted. Check `show cluster` and the database's replication history. Force with `replicate <server> <path>` from the console if needed. Re-check after the next cycle. Escalate if it persists more than 24 h. |
| `HOME_NOT_IN_CLUSTER` | Info | Home server is not one of the 4 members | Expected for users homed elsewhere. If unexpected, fix `HomeServers` / the mapping before the next batch. |
| `UNVERIFIED` | Info | A member had no list | Collect the missing list (R1) and run again. |

**Orphans (`3_orphans.csv`):**
- **SizeMB under 1** → leftover from a failed run. Verify, then delete with AdminP **after approval**.
- **Has data** → a deleted or renamed user, or a path typo. Find the owner (title, ACL, last modified) **before** anything else.

**Never delete a file with data without written sign-off from the mail owner and change approval.** An orphan that also appears in `AlsoOn` on other members is one replica set: handle it as one item.

### R4 - Verify and close

1. Re-run R1 (fresh lists on all 4) and R2.
2. Exit criteria:
   - `2_exceptions.csv` holds no Critical or High rows.
   - Coverage is 100 % on all four members (excluding agreed exceptions).
   - Agent 13 `DryRun=1, RecoverCheckReplicas=1` says there is nothing to do.
3. Keep as evidence: the final `CLUSTER_<time>` folder, the 13 plan CSV, and the change ticket.
4. Set `DryRun=1` again. Remove `RecoverMaxCreates` if you set it.

---

## 4. Data handling

The report files contain user names and mail file paths. Store them in the restricted `C:\BulkReg\reconcile\` folder. Do not e-mail them outside the admin team. Apply `AuditFolderRetentionDays` to them like other audit output.

## 5. Open follow-ups (not done in this change)

- **Code fix for F1** is written (4.6.1 DRAFT in `BulkRegAgents` and `BulkRegRecover`). Still to do: Designer build (paste both libraries, recompile all agents), a pilot on 2–3 test users (one user whose home copy was removed while a DR replica stays: 08 and 13 must report `HOME_MISSING_COPY_ELSEWHERE` and create nothing), and the release bump (`VERSION`, `BR_VERSION`, agent headers).
- Optional hardening of F1: treat an unreachable cluster member as "unknown" and refuse to create (today `BR_MailFileExists` returns False for a server that does not answer).
- Optional: agent 09 could add a `ReplicaCoverage` column using the inventories it already loads for every member.
