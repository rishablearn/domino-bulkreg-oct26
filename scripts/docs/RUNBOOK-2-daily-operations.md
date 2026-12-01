# RUNBOOK 2: Daily operations

Applies to BulkReg **4.7.0**. Environment: one mail cluster of 4 RHEL servers (DC1, DC2 = home servers; DR1, DR2 = replicas), agents run from bulkreg.nsf > **Actions > BulkReg 1. … 5.** (five category submenus) in the Windows Domino Administrator client.

Use this runbook every working day to register new DirSync users and keep the system healthy. If a check below fails, or users are missing, duplicated or half-registered, switch to **`RUNBOOK-1-check-reconcile-repair.md`**.

> **Status (2026-11-30):** the 4.7.0 code is installed and compiles on Domino (jump database, section U). The agents have not yet run in production: do the 2-user pilot (first time only, step R0) before the first real batch.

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
| Weekly | W1–W3 | 1–2 h |
| Monthly | M1–M2 | 30 min |
| New kit release | U0 (once), U1–U9 | 30–60 min |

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

**R0. First time only:** run R1–R11 once with a **2-user pilot** batch (set `Include=N` on all other rows in R3). Check both users fully before the first real batch. If 02 made a short name unique (`WARN:SHORTNAME_MADE_UNIQUE`), include one such user and, after the next full DirSync resync, check that the Person document still has the unique `ShortName` (README section 5).

| # | Do | Check |
|---|---|---|
| R1 | Run **01 - Preflight Check**. | 0 errors. Create any mail folder listed in `C:\BulkReg\audit\BulkReg_Preflight_<run>_mailfolders.txt` on **all 4** servers before going on. |
| R2 | Run **02 - Build Batch**. | `C:\BulkReg\batches\BATCH-<id>.csv` + `_summary.txt`. Nothing registered yet. Users without an Internet address are in `…_skipped_no_internet_address.csv` (picked up automatically once AD provides it). |
| R3 | **Review** `BATCH-<id>.csv` in Excel: names (`NotesName`, `FullNameAfter`), `HomeServer`, `MailFile`, policy. Rows with `WARN:SHORTNAME_MADE_UNIQUE` in `Issues`: the short name from AD already belongs to another registered person (different `objectGUID`), so this user gets the `ShortName` shown (e.g. `102939ops2`); the Notes name keeps the AD short name. A clash without that proof shows as `ERROR:DUPLICATE_REGISTERED` instead: resolve it with Runbook 1, D10. Set `Include=N` for anyone who must not be registered. Save as **CSV UTF-8**. | You would sign this list off |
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
| W3 | **AD leavers** (agent 15), the day after DirSync's weekly **full resync**: see W3 below | Plan read, approved changes done |

### W3. Deprovision users deleted in Active Directory (agent 15)

DirSync does **not** delete registered users when their AD account is deleted (HCL 14.5). It only marks them at its next **full resync** (default: about once a week). Agent 15 finds those marks and takes the users out in two stages: **DISABLE** (added to the deny group, reversible), then after `DeprovGraceDays` (30) **DELETE** through AdminP. A user who is back in AD before that is **reinstated** automatically.

**Once, before the first live run (P1–P6):**

| # | Do | OK when |
|---|---|---|
| P1 | Directory Sync Configuration document, Basics tab: **"Create Admin Delete request for registered Domino users upon Active Directory delete" = No** (the HCL default). Otherwise DirSync deletes users itself, without the grace period and the checks below. | Field is No |
| P2 | Create the group in `DeprovDenyGroup` (for example `BulkReg-Deny-ADLeavers`), type **Deny List only**, and add it to **Not access server** on the Security tab of **every** server's Server document. Agent 15 checks the group type (`DeprovDenyGroupType=3`) but **cannot** check the Server documents: do it by hand. Deleted users stay in this group for good; when it becomes very large, start a second group and nest it. | Group exists; listed on all servers |
| P3 | Create `DeprovProtectGroup` (for example `BulkReg-Never-Deprovision`) with service accounts, administrators and anyone on **legal hold**. Direct members only: nested groups are not expanded. | Group exists |
| P4 | **Legal / compliance approval** for the mail and ID rules: `DeprovMailAction=2` deletes the mail file on every replica (no recovery except from backup); `DeprovVaultAction=0` keeps the ID in the vault, marked inactive. Set `DeprovMailAction=0` if mail must be retained. | Approval in the ticket |
| P5 | **Pilot the detection rule:** delete 1–2 **test** accounts in AD, wait for (or start) a DirSync full resync, open the Person documents. The built-in rule expects `AvailableForDirSync` present and `objectGUID`, `$$LdapDN` gone (based on a Domino 11 report, not on HCL documentation). If your directory looks different, set `DeprovSelect` to a selection formula that matches only those users. | Dry run lists exactly the test users as `WOULD_DISABLE`. No test user shows `SKIP_AMBIGUOUS_NAME` (name lookup works) or `SKIP_NO_BULKREG_RECORD` (registered by 03). Every other `SKIP_NO_BULKREG_RECORD` row is a Domino-native account the rule also matches: proof that the BulkReg-record check is needed |
| P6 | Pilot the stages with `DeprovGraceDays=1` on the test users (in a small test directory the mass-change brake allows only 1 change of each kind per run: pilot with one test user at a time, or raise `DeprovStopPercent` for the pilot only): DISABLE → next day DELETE → check the Administration Requests database, the deny group and that the mail file is gone on all 4 servers. Also restore one test account in AD during the grace period: it must come back as `REINSTATED`. Then set `DeprovGraceDays=30` again. | All three outcomes seen |

**Every week (after the full resync):**

| # | Do | Check |
|---|---|---|
| W3.1 | `DryRun=1`. Run **15 - Deprovision AD Leavers**. | `DEPROV_DRYRUN_<run>.csv` in `C:\BulkReg\reconcile\` |
| W3.2 | Read the plan. `WOULD_DISABLE` = newly gone from AD. `WOULD_DELETE` = disabled for 30+ days and still gone. `WOULD_REINSTATE` = back in AD. `WAIT`, `PENDING_ADMINP` = nothing to do. `MANUAL_*`, `SKIP_*` = a person decides (Runbook 1, F7). | Every `WOULD_DELETE` name confirmed as a leaver by HR / the AD owner |
| W3.3 | **If the run says BLOCKED** (mass-change brake): change nothing. A large number of "leavers" at once almost always means a DirSync problem (LDAP filter, Directory Assistance base, AD outage). Escalate to the DirSync / AD owner. Raise `DeprovStopPercent` only after the number is confirmed real. | Cause known |
| W3.4 | Back up `names.nsf`. `bulkreg.cmd DryRun Off`, run 15 again, type `DEPROVISION`. `bulkreg.cmd DryRun On`. | `DEPROV_LIVE_<run>.csv`; snapshots in `C:\BulkReg\secure\DEPROV_<run>\` |
| W3.5 | Administration Requests database: the Delete User requests run without errors (mail file deletion on every replica). | No failed requests |

**Undo:** a DISABLED user is undone by removing the name from the deny group **and** the item `BRDeprovState` from the Person document (or automatically when the user is back in AD). After DELETE only backups help: the Person document from its DXL snapshot or the `names.nsf` backup, the mail file from the mail backup, the ID from the vault (marked inactive).

---

## M. Monthly

| # | Do | OK when |
|---|---|---|
| M1 | **10 - Audit Log Maintenance**: with `DryRun=1` first (reports only), then `DryRun=0`, run again, type `PURGE`, then `DryRun=1`. Retention (`LogEntryRetentionDays`, `LogAuditRetentionDays`, `AuditFolderRetentionDays`) must be agreed with audit/compliance. | Old log documents exported to CSV, verified, then purged |
| M2 | `bulkreg.cmd Versions`, and the jump database **1. CHECK** (U3). | Every line PASS; CHECK OK; audit database usable |

---

## U. New kit release: update with the jump database

Every release is installed into `bulkreg.nsf` by the **jump database** `BulkReg_Update.nsf`: it imports every library and agent of the kit through **DXL**, compiles and signs them, and adds the new keys to your `bulkreg.ini` without changing your values. No pasting in Designer. Every run is recorded in the **audit database** (`bulkreg_log.nsf`). Do this on a quiet day, never in the middle of a batch or a repair (Runbook 1).

**U0. Once: create the jump database**

The kit must be in `C:\BulkReg\kit` (a Git clone; README section 4.1). The jump database reads all code from there; only the two jump files below are pasted.

| # | Do | OK when |
|---|---|---|
| U0.1 | File > Application > New: `BulkReg_Update.nsf`, **local**, template *-Blank-*. ACL: your admin ID **Manager**, -Default- **No Access**. | Database exists |
| U0.2 | Open `BulkReg_Update.nsf` in Designer > Code > Script Libraries > New LotusScript Library **`BulkRegUpdate`**. Open `C:\BulkReg\kit\lotusscript\jump\BulkRegUpdate.lss` in Notepad (Ctrl+A, Ctrl+C), click in the Designer editor, Ctrl+A, Ctrl+V, Ctrl+S. | Saved without errors |
| U0.3 | New agent **`BulkReg Update\Update from kit`**: Shared, LotusScript, *On event > Action menu selection*, Target *None*. Paste `C:\BulkReg\kit\lotusscript\jump\JumpAgent_UpdateFromKit.lss` the same way, Ctrl+S. | Saved without errors |
| U0.4 | Sign the database with your admin ID (the one that signs `bulkreg.nsf`). | Signed |
| U0.5 | First install only (if you already have a `bulkreg.nsf` with BulkReg agents, keep it and skip this step): create an **empty** local `bulkreg.nsf` (template *-Blank-*, locally encrypted, only your admin ID in the ACL). Add no code: U3–U8 install everything and ask you to confirm the **first install**. | Empty database exists |

These two elements are the **only** code you ever paste, and they are also the DXL templates for a first install: keep their names and the agent settings exactly. Repeat U0.2–U0.4 only when the sync script says `lotusscript/jump` changed.

**Every release**

| # | Do | OK when |
|---|---|---|
| U1 | No BulkReg agent running (audit database view *1. Runs*: nothing `RUNNING`); no open batch you still need today (`bulkreg.cmd Batches`). Close Designer. | Quiet |
| U2 | Pull the kit: `scripts\windows\BulkReg_SyncFromGitHub.ps1 -DryRun`, then without `-DryRun`. | Sync says which `.lss` and ini files changed |
| U3 | Jump database > Actions > **BulkReg Update\Update from kit** > **1. CHECK**. Answer: kit folder (`C:\BulkReg\kit`), live `bulkreg.ini`, `bulkreg.nsf`, output folder (`C:\BulkReg\update`). They are remembered next time. | **CHECK OK**: every element imports and compiles on a scratch copy; nothing changed. The message says *form and 8 views present* for the audit database |
| U4 | If the message says the audit database is **not usable**: fix `LogServer` / `LogDb` in `bulkreg.ini` or your access (Author or higher). If it lists **missing views or form**: run *00 - Set Up Log Database* in `bulkreg.nsf`. Then U3 again. | Audit database OK |
| U5 | Back up `C:\BulkReg\config\bulkreg.ini` (the jump agent also makes `bulkreg.ini.bak.<run>`). | Backup in the ticket |
| U6 | Run the agent again > **2. UPDATE**. After the scratch test a short confirmation shows how many elements are **replaced** and which are **new** (the full list is in the report). Type `UPDATE` (any case) in the field and click **OK**. An existing `bulkreg.nsf` is updated in place: names are matched ignoring case, extra blanks, aliases and the `BulkReg\` menu part; every agent gets the kit's name in its category submenu (BulkReg 1. Setup … 5. Maintenance; an agent with another name is moved: imported under the kit name, old note removed); every agent is set to Action menu selection / Target None. | **UPDATE DONE**; design backup `bulkreg_backup_<run>.nsf` next to `bulkreg.nsf`. If the result says **Not updated**, nothing was changed: run again and type `UPDATE` |
| U6a | If it lists **old agents not in the kit** (for example `BulkReg\07 - Create Mail Files` from 4.1): answer **Yes** to remove them (they stay in the backup), or **No** to keep them. | Actions menu shows only the kit's agents |
| U7 | In the same run, the **bulkreg.ini** question: read the keys it will add, answer **Yes**. | *N key(s) added, all your values unchanged* |
| U8 | Close and reopen `bulkreg.nsf`. Open the **Actions** menu: five submenus **BulkReg 1. Setup … BulkReg 5. Maintenance**, every agent visible. Run `bulkreg.cmd Versions`. Audit database view *1. Runs*: the run `16-Update LIVE-PRODUCTION` is `FINISHED`. | Five submenus; every line PASS |
| U8a | Run **BulkReg 1. Setup > 06 - Install Welcome Page** once: the welcome page is stored in the database and shows the new menu names only after this. Delete design backups you no longer need (keep the one from **before** the release until the pilot passed). | Welcome page shows the submenus |
| U9 | Pilot the release before production use: one test batch (R0), and what the release notes ask for (README section 6, "What is new"). For 4.7.0: Runbook 1, D6 with `RecoverMaxCreates=10`, and W3 P1–P6 before any live run of agent 15. | Pilot OK |

**If it fails**

| Message | Meaning | Do |
|---|---|---|
| `TEST IMPORT FAILED` / `TEST CHECK FAILED` | An element does not import or compile on the scratch copy | Nothing was changed. Open the named `*_log.xml` in the run folder; send it with the report. The scratch copy `bulkreg_updtest_<run>.nsf` is kept for diagnosis: delete it afterwards |
| `audit database ... cannot be used` | `LogServer` / `LogDb` wrong, server down, or access below Author | Nothing was changed. U4 |
| `UPDATE FAILED part-way` / `UPDATE INCOMPLETE` | The real import stopped after the scratch test passed | `bulkreg.nsf` may be partly updated. Designer > File > Application > **Replace Design** from `bulkreg_backup_<run>.nsf` (a design copy, **never rename it** to `bulkreg.nsf`), then escalate |
| `Not updated: you cancelled ...` / `Not updated: you typed '...' instead of UPDATE` | The confirmation was cancelled or another word typed | Nothing was changed (the scratch test was OK). Run again, choose 2, type `UPDATE` |
| `WARNING: lib ... exists in bulkreg.nsf but holds no code` | The element is empty (for example never saved after a compile error) | Normal: it is refilled from a sibling's DXL. Nothing to do |
| `moved agent '01 - ...' -> 'BulkReg 2. Register users\01 - ...'` | An agent got its kit name in its category submenu; the old one was removed | Normal. U8, U8a |
| `ini update failed while <step>: ...` | A file in the named step was not found or not readable | `bulkreg.nsf` is updated; the ini is unchanged (or restored, the message says so). Check the named file, then run the agent with **3. bulkreg.ini only**, or `bulkreg.cmd IniUpgrade -Yes` |
| `No DXL template for ...` (REJECTED_*.xml in the run folder) | No usable template was found | Nothing was changed. Send the report and the first 40 lines of one REJECTED file |
| `READ-BACK CHECK FAILED` (ini) | The new ini did not read back as expected | Your original `bulkreg.ini` was restored automatically. Use `bulkreg.cmd IniUpgrade` instead and report it |
| `not a BulkReg tool database` / `backup or scratch copy` | Wrong file chosen as target (it has other code but no `BulkRegCommon`) | Choose the real `bulkreg.nsf`, or a new **empty** one for a first install |
| `No template for the new ...` | The jump database lacks its own library or agent, or they were renamed | Repeat U0.2–U0.4 with the exact names |

Manual paste in Designer still works as a fallback (not needed for a first install): paste the changed `.lss` files (libraries first: `BulkRegCommon`, `BulkRegAgents`, `BulkRegRecover`, `BulkRegDelete`, `BulkRegDeprov`, `BulkRegIdInv`, then the agents), Tools > Recompile All LotusScript, sign, then `bulkreg.cmd IniUpgrade -Yes`.

---

## Quick fixes

| Symptom | Likely cause | Fix |
|---|---|---|
| 02 builds nothing | Users held by an open/stopped batch, duplicates, or no Internet address | `bulkreg.cmd Batches`; finish or close old batches (Runbook 1, D1). Then 13 dry run shows the reason per user |
| 03 stops mid-batch | `STOP.txt`, Notes hang, time-out | `bulkreg.cmd Unstop`, close and reopen Notes, run 03 on the same file: it resumes |
| `ERROR:SHORTNAME_NOT_UNIQUE` or `SKIPPED_DUPLICATE` "short name … used by NoteID … since the batch was built" | No free short name, or the unique name was taken after 02 | Rebuild the batch (R2); check the other holders in the directory |
| 03 stops at a wrong name | Name in the batch file differs from the directory | Correct or exclude the row (`Include=N`), save, dry run again |
| 04 shows `REPLICAS_MISSING` after 24 h | AdminP backlog, disk or ACL on the DR server | `tell adminp process all` on that server; check Administration Requests; otherwise Runbook 1, D7 |
| 04 shows `NOT_IN_VAULT` | Policy or vault problem | **Do not run 03 again for the user.** Check the policy and the vault; escalate to the Domino owner |
| Notes very slow or hangs after hours | Long single client session | Close Notes completely, reopen, run again. Use smaller `BatchSize` / `MailCreateMaxPerRun` |
| `bulkreg.cmd Versions` FAILs after a kit pull | `bulkreg.nsf` still has the old code | Section U (jump database) |
| Unexpected IDs, certificates, or a password/ID file outside its folder | Possible security incident | `bulkreg.cmd Stop`, do not fix it yourself, call the Domino / security owner |
