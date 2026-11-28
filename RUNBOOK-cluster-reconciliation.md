# RUNBOOK: Mail cluster reconciliation (2 DC + 2 DR, Domino on RHEL)

Applies to BulkReg **4.6.0** plus the **4.6.1 DRAFT** changes in `BulkRegAgents` and `BulkRegRecover`. Last updated 2026-11-28. Written from a code review of the kit.

**Nothing here has been run against the production Domino cluster yet.** The report script was tested only on synthetic data. The LotusScript changes have not been compiled. Every count you act on must come from your own run.

**Environment this runbook assumes:**

| Role | Servers | OS | Holds |
|---|---|---|---|
| Home mail servers (DC) | DC1, DC2 | RHEL, data directory `/local/notesdata` | about 2,500 home mail files each, plus a replica of the other server's files |
| DR mail servers | DR1, DR2 | RHEL | a replica of every mail file |
| BulkReg admin workstation | 1 | Windows, Domino Administrator client | runs the agents and the report script |

All four servers form **one** Domino mail cluster (`MailClusterServers` lists all four). So **every member should hold every mail file: about 5,000 on each server.**

**Goal:** prove that every registered user's mail file exists on all four members. List every gap and every file nobody owns. Fix each gap with the least risky tool, then re-run until the report is clean.

---

## 1. What already exists (use these first)

| Tool | What it does for the cluster | Limit |
|---|---|---|
| **Agent 09 - Reconcile** | Directory vs **home server**: missing users, missing/incomplete mail files, orphans, duplicates → `RECON_<run>_*.csv`. Reads each user's home server from the Person document, so users on DC1 and DC2 are both covered. | Does **not** check replicas on the other members (F2). |
| **Agent 04 - Verify** | Per **batch**: `REPLICAS_OK n/n` or `REPLICAS_MISSING` by **replica ID** | One batch at a time. No DC/DR view. |
| **Agent 13 - Recover Users** with `RecoverCheckReplicas=1` | Per user, all users: replica ID check on every member; requests missing replicas through AdminP. DryRun writes `RECOVER_<run>_plan.csv`. | `RecoverCheckReplicas=0` by default. Slow: one remote open per user per member. |
| **Agents 08 and 13 (4.6.1 DRAFT)** | Before creating a missing home mail file, check every member. They **refuse to create** when a copy exists elsewhere (`HOME_MISSING_COPY_ELSEWHERE`) or a member does not answer (`MEMBER_UNREACHABLE`). | Not compiled or piloted yet (section 5). |
| **Listing script** `scripts/linux/bulkreg_list_mailfiles.sh` | File list per RHEL server (path, size, time). Read-only. Follows symlinked mail folders. | Lists files, not replica IDs. Does not follow Domino `.dir` links (it warns about them). |
| **Report script** `scripts/windows/BulkReg_ClusterReconcile.ps1` | One **user × 4-server matrix**: DC/DR copy counts, status, severity, remediation; orphans per member; coverage per member; HTML report. | Offline. It proves a **path** exists, not that it is a replica, so confirm with agent 13 before acting. |

**Bottom line:** the repair tools exist (08, 13, AdminP). The report script adds the missing piece: **one consolidated cross-cluster view**. It changes nothing in Domino.

---

## 2. Findings from the review and their status

Source: code reading only, nothing compiled or run.

| # | Severity | Finding | Status |
|---|---|---|---|
| F1 | **Critical** | Agents 08 and 13 checked only the **home server** before creating a mail file. If the home copy was lost but a replica survived on another member, they created a **new, unrelated database** (new replica ID) at the same path. Replica requests then failed and the user's mail was split. Agent 03 already checked every member. | **Fixed in code (4.6.1 DRAFT), not compiled.** `BR_RepairOne` (08), `BRR_Classify` and `BRR_CreateOne` (13) now check every member with `BR_MailFileExistsAny`. If a copy exists elsewhere, the user is set to `HOME_MISSING_COPY_ELSEWHERE` and nothing is created. **Until the build is piloted, keep the manual rule:** never run 08/13 for users the report marks `HOME_MISSING_COPY_ELSEWHERE`. |
| F1b | High | The F1 check treated a member that **does not answer** as "no copy", so 08/13 could still create a duplicate while DR was down. | **Fixed in code (4.6.1 DRAFT), not compiled.** New `BR_ReplicaServersDown`: if any member does not answer, 08 skips the user and 13 plans it as `MEMBER_UNREACHABLE` / `MANUAL`. The reachability cache is reset at the start of every 08 and 13 run. |
| F2 | High | Agent 09 reports `OK` once the home copy exists. Missing DR replicas never appear in any 09 file. | **Mitigated:** use the report script for coverage and agent 13 (`RecoverCheckReplicas=1`) for replica ID proof. |
| F3 | Medium | The template `bulkreg.ini` has `MailClusterServers=` (empty) and `RecoverCheckReplicas=0`. If the **live** ini is the same, 03 requests no replicas at all. | **Check the live ini** (R0). It must list all four members. |
| F4 | Low | `BR_CheckReplicas` counts a replica at a **different path** as OK; it only writes a WARN to the log. | **Open (accepted).** Search the 04/13 debug log for `is at a different path`. The report shows such a file as missing at the expected path and as an orphan where it really is. |
| F5 | Low | AdminP Create Replica fails when a **non-replica** file already sits at the destination path. 13 reports `FAILED`. | **Manual** (R3, `HOME_MISSING_COPY_ELSEWHERE` steps). |
| F6 | Low | README said the Admin Guide matches the kit (it is 4.4.0) and implied `MailFileNaming=LASTNAME` (the template uses `SHORTNAME`). | **Fixed** in `README.md`. |
| F7 | High (RHEL) | The Linux listing script did not follow **symlinked** mail folders (`mail1 -> /mnt/mail1`). Every file in such a folder would have been reported missing. | **Fixed:** `find -L`, plus a warning for Domino `.dir` links. Syntax-checked; not yet run on RHEL. |
| F8 | Low | The draft headers said `Version 4.6.1 DRAFT`, so `bulkreg.cmd Versions` would have failed. | **Fixed:** headers read `Version 4.6.0 + 4.6.1 DRAFT changes` until the release is built. |

---

## 3. Procedure

### R0 - Prerequisites (once, about 15 min)

1. On the BulkReg workstation, open the **live** `C:\BulkReg\config\bulkreg.ini` and confirm:
   - `MailClusterServers` lists all four members, with the exact Domino names, for example `DominoADMail/Demo,DominoADMail2/Demo,DominoADMailDR1/Demo,DominoADMailDR2/Demo`.
   - `HomeServers` lists only the two DC servers.
   - `ServerOS=LINUX` and `ServerDataDir=/local/notesdata` (or your real data directory).
   - `DryRun=1`.
2. On a DC server console, run `show cluster`. All four members must be in the cluster and reachable.
3. On each RHEL server, check how the mail folders are mounted:
   ```bash
   ls -ld /local/notesdata/mail* /local/notesdata/*.dir 2>/dev/null
   ```
   Symlinks (`mail1 -> /mnt/...`) are fine. A `.dir` file is a Domino directory link: list its target as well (the script warns).
4. Copy `scripts/linux/bulkreg_list_mailfiles.sh` to each RHEL server and make it executable (`chmod 755`).
5. Agree a **change window** for remediation (R3). The report itself (R1–R2) is read-only and can run any time.

### R1 - Collect (read-only; all four lists within one hour)

1. **On each of the 4 RHEL servers**, as the Domino OS user (`notes` below; use yours):
   ```bash
   sudo -u notes ./bulkreg_list_mailfiles.sh /local/notesdata "DominoADMail/Demo"
   ```
   Use the server name **exactly as in `MailClusterServers`**. Each run writes `maillist_<server>_<time>.csv` and prints the file count. Expect about 5,000 per server. A much lower number usually means an unlisted `.dir` link or mount.
2. Copy the four CSV files to `C:\BulkReg\maillists\` on the workstation (scp or WinSCP). Older lists may stay; the report uses the newest list per server.
3. In bulkreg.nsf, run **09 - Reconcile** (leave the expected-users prompt empty, or give your master list). Note the path of `RECON_<run>_all.csv`.

### R2 - Run the cross-cluster report (read-only, minutes)

On the Windows workstation:
```bash
powershell -ExecutionPolicy Bypass -File C:\BulkReg\kit\scripts\windows\BulkReg_ClusterReconcile.ps1 -ReconAll C:\BulkReg\reconcile\RECON_<run>_all.csv -MailListDir C:\BulkReg\maillists -DCServers "DominoADMail/Demo,DominoADMail2/Demo" -DRServers "DominoADMailDR1/Demo,DominoADMailDR2/Demo"
```

Output goes to `C:\BulkReg\reconcile\CLUSTER_<time>\`:

| File | Use |
|---|---|
| `report.html` | Management view: KPIs, coverage per member, counts per status with remediation, first 500 exceptions |
| `1_matrix.csv` | Every registered user: Y/N/? and MB on each member; `CopiesDC`, `CopiesDR`; `Status`; `AllIssues`; `MissingOn`; `CopyFoundOn`; `Remediation` |
| `2_exceptions.csv` | The work list: every row that is not `OK`. Filter on `Status`. |
| `3_orphans.csv` | Files in `mail1..mailN` on a member that no Person document uses |
| `4_server_summary.csv` | Per member: list used and its age, expected, present, missing, shells, orphans, coverage % |

**What a healthy result looks like:**

| Member | Expected | Present | Coverage |
|---|---|---|---|
| DC1 | ~5,000 (all registered users) | = Expected | 100 % |
| DC2 | ~5,000 | = Expected | 100 % |
| DR1 | ~5,000 | = Expected | 100 % |
| DR2 | ~5,000 | = Expected | 100 % |

Read the **WARNINGS** block first. A missing or old list, or lists written hours apart, makes the result unreliable: fix that and run again. If every user shows `REPLICA_MISSING` on one particular server, check that server's list (wrong server name, folder not listed) before suspecting replication.

Optional thresholds: `-ShellMaxBytes` (default 1 MB, as agent 13), `-SizeDriftPct` (default 50), `-MaxListAgeHours` (default 24), `-OrphanFolderPattern '^mail\d*$'` (also scans the old `mail` folder).

**Upper and lower case:** the report matches paths case-insensitively. RHEL file names are case-sensitive, so a file named `Mail1/Smith.nsf` counts as present even if Domino cannot open it as `mail1/smith.nsf`. Agent 13's replica ID check (which opens each file) catches that.

### R3 - Remediate, most severe first

Fix rows in the order below. **Always run agent 13 with `DryRun=1, RecoverCheckReplicas=1` first.** Its plan confirms by **replica ID** what the file lists can only suggest. Stop and escalate if 13 disagrees with the report.

| Status | Sev. | Meaning | Remediation (exact path) |
|---|---|---|---|
| `NO_MAIL_ITEM` | Critical | Registered, but the Person document has no MailServer/MailFile | Manual: confirm the right server and path, set both items in the Person document, then 08 for that user (scope file `RECON_<run>_gaps.csv`). |
| `MISSING_EVERYWHERE` | Critical | No copy on any of the 4 members | Agent 13: `DryRun=1` → review the `CREATE_MAIL` row → pilot `RecoverMaxCreates=10`, `DryRun=0`, type `RECOVER` → run again with `RecoverCheckReplicas=1` to request replicas. If the user had mail before, raise a **restore from backup** ticket first: a new file is empty. |
| `HOME_MISSING_COPY_ELSEWHERE` | Critical | Home server has no copy, but another member does (`CopyFoundOn`) | **Do NOT run 08/13 for these users until the 4.6.1 build is piloted (F1).** 1) Open the surviving copy and confirm it is the user's (title, ACL, recent mail). 2) Confirm the home path is really empty (Admin client > Files tab on the home server); a list the ID could not fully read is not proof. 3) Admin client > Files > select the database on the surviving server > **Database > Create Replica(s)** → home server, **same path**, copy ACL. Or point MailServer at the surviving member if it should become the home server. 4) Re-run 13 `DryRun=1, RecoverCheckReplicas=1` and request the remaining replicas. |
| `HOME_SHELL` | High | Home copy is under 1 MB (cut-off or empty) | 1) Check it is not still being copied (size growing, AdminP request pending). 2) If a member holds a full copy (`_MB` columns), handle it like `HOME_MISSING_COPY_ELSEWHERE` and do not replace. 3) Otherwise run agent 13 with `RepairRemoveEmptyShells=1` (it only replaces files with no data inside BulkReg folders), then request replicas. |
| `NO_DR_COPY` | High | Home is fine; **neither** DR member has a copy. The user has no mail if the DC is lost. | Agent 13 with `RecoverCheckReplicas=1`: `DryRun=1` → plan shows `REQUEST_REPLICAS` → `DryRun=0`. On the DR consoles run `tell adminp process all` and watch the Administration Requests database for failures (disk space or ACL errors are common). Re-run R1–R2 after AdminP has run. |
| `REPLICA_MISSING` | Medium | Home is fine; some members (but not both DR) have no copy | As `NO_DR_COPY`. For one batch only, agent 04 also requests and verifies. |
| `REPLICA_SIZE_DRIFT` | Low | A member copy is less than 50 % of the home size | Usually replication is behind or an initial copy was interrupted. Check `show cluster` and the database's replication history. Force with `replicate <server> <path>` from the console if needed. Re-check after the next cycle; escalate if it persists more than 24 h. |
| `HOME_NOT_IN_CLUSTER` | Info | Home server is not one of the 4 members | Expected only for users homed elsewhere. If unexpected, fix `HomeServers` or the mapping before the next batch. |
| `UNVERIFIED` | Info | A member had no list | Collect the missing list (R1) and run again. |

**States that appear in agent 13's plan (4.6.1 DRAFT), not in the report:**

| 13 state | Meaning | Action |
|---|---|---|
| `HOME_MISSING_COPY_ELSEWHERE` / `MANUAL` | 13 found a surviving copy on another member and will not create one | Follow the `HOME_MISSING_COPY_ELSEWHERE` row above. |
| `MEMBER_UNREACHABLE` / `MANUAL` | Home copy missing and at least one member did not answer | Bring the member back (`show cluster`), then run 13 again. Never force a create while a member is down. |
| `SERVER_UNREACHABLE` / `MANUAL` | The home server itself did not answer | Fix the server, then run again. |

**Orphans (`3_orphans.csv`):**
- **SizeMB under 1** → leftover from a failed run. Verify, then delete with AdminP **after approval**.
- **Has data** → a deleted or renamed user, or a path typo. Find the owner (title, ACL, last modified) **before** anything else.

**Never delete a file with data without written sign-off from the mail owner and change approval.** An orphan that also appears in `AlsoOn` on other members is one replica set: handle it as one item.

### R4 - Verify and close

1. Re-run R1 (fresh lists on all four) and R2.
2. Exit criteria:
   - `2_exceptions.csv` holds no Critical or High rows.
   - Coverage is 100 % on all four members (excluding agreed exceptions).
   - Agent 13 `DryRun=1, RecoverCheckReplicas=1` reports nothing to do.
3. Keep as evidence: the final `CLUSTER_<time>` folder, the 13 plan CSV and the change ticket.
4. Set `DryRun=1` and `RecoverCheckReplicas=0` again. Remove `RecoverMaxCreates` if you set it.

---

## 4. Data handling

The report files contain user names and mail file paths. Store them in the restricted `C:\BulkReg\reconcile\` folder and delete the copied lists from the RHEL servers' working directories after use. Do not e-mail them outside the admin team. Apply `AuditFolderRetentionDays` to them like other audit output.

## 5. Open follow-ups

- **Build and pilot the 4.6.1 DRAFT** (F1, F1b): in Designer paste `BulkRegAgents` and `BulkRegRecover`, recompile all LotusScript, re-sign. Pilot on 2–3 test users:
  1. Remove a test user's home copy while a DR replica stays. 08 and 13 must report `HOME_MISSING_COPY_ELSEWHERE` and create nothing.
  2. Stop one DR server (test window) with a test user whose mail file is missing everywhere. 08 must skip and 13 must plan `MEMBER_UNREACHABLE`; nothing is created.
  3. With all members up, a user missing everywhere is created and replicas are requested as before.
  Then bump the release (`VERSION`, `BR_VERSION`, agent headers, CHANGELOG).
- **Run the listing script once on RHEL** and compare its count with `find -L /local/notesdata/mail* -maxdepth 1 -iname "*.nsf" | wc -l` before relying on it.
- Optional: agent 09 could add a `ReplicaCoverage` column from the inventories it already loads for every member.
- Optional: F4, report a different-path replica in the `REPLICAS_OK` text (touches `BulkRegCommon`).
