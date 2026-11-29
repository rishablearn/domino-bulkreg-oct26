# BulkReg 4.7.0 – Bulk registration of DirSync users in HCL Domino (ID Vault)

Run from the **HCL Domino Administrator client on Windows** · Domino 14.x · mail servers on RHEL or Windows.

**Two documents, nothing else to read:**

| Document | Use it for |
|---|---|
| **`README.md`** (this file) | What the kit is, first-time setup, upgrade, configuration, agents, scripts |
| **`RUNBOOKS.html`** | Operations, step by step. **Runbook 2:** every working day (register users, daily/weekly/monthly checks). **Runbook 1:** check, reconcile and repair when something is wrong |

Older guides, deployment notes, the release history and retired scripts are in `archive/` (see `archive/README.md`). They are kept for reference only.

> **Not yet compiled or run against Domino.** The code is written against the HCL 14.5 documentation. Do the pilot (Setup, step 9) before any production batch.

---

## 1. What it does

DirSync creates Person documents for AD users, but those users have no Notes ID and no mail file. BulkReg turns them into **full Domino users** in **reviewed batches**, using `NotesRegistration` on the existing Person document. For each user it:

- creates a **Notes ID**, deposited in the **ID Vault** through the policy;
- creates a **mail file** on the user's **home server** (for example `mail1/smith.nsf`) and points the Person document at it;
- requests a **replica of the mail file on every other mail-cluster member** (AdminP Create Replica, same path).

Every action is audited (CSV per run in `C:\BulkReg\audit\` and the central log database `bulkreg_log.nsf`). Nothing is registered without a batch file you reviewed, a dry run, and the batch ID typed as approval.

**Reference environment:** one mail cluster of 4 servers. DC1 and DC2 are home servers (about 2,500 users each); DR1 and DR2 hold replicas. Every member holds every mail file.

---

## 2. Kit contents

```
README.md, RUNBOOKS.html   the two documents
VERSION                    current release (4.7.0)
config/        bulkreg.ini, server_mapping.csv               (templates, no secrets)
lotusscript/   BulkRegCommon, BulkRegAgents, BulkRegRecover, BulkRegDelete   (script libraries: all code)
               Agent00 ... Agent14                           (one-line agents: Use + Call BR_Run...)
scripts/windows/  bulkreg.cmd + bulkreg.ps1                  helper (Check, DryRun, Batches, Stop, Versions ...)
                  BulkReg_ClusterReconcile.ps1               cross-cluster mail report (read-only)
                  BulkReg_ListMailFiles.ps1                  mail-file list of a Windows mail server (read-only)
                  BulkReg_WatchNotes.ps1                     Notes client handle/memory watcher (read-only)
                  BulkReg_SyncFromGitHub.ps1                 safe pull of the kit from GitHub
scripts/linux/    bulkreg_list_mailfiles.sh                  mail-file list of a RHEL mail server (read-only)
scripts/mac/      sync_to_github.sh                          commit + push from the Mac
scripts/docs/     RUNBOOK-1/2 .md + build_runbooks.py        source of RUNBOOKS.html
tools/            BulkReg_AuditViewer.html                   offline viewer for audit CSVs
archive/          older documents and retired scripts
```

---

## 3. Agents (bulkreg.nsf > Actions > BulkReg)

| Agent | What it does | Changes Domino? |
|---|---|---|
| 00 - Set Up Log Database | Creates the views of `bulkreg_log.nsf` (database owner, once) | Log DB design only |
| 01 - Preflight Check | Checks environment, mapping and candidates; writes the mail folders to create | No |
| 02 - Build Batch | Writes `BATCH-<id>.csv` + summary for review | No |
| 03 - Register Batch | Registers the `Include=Y` rows of a reviewed batch (dry run first, type the batch ID) | **Yes** |
| 04 - Verify Registration and Vault | Registration, vault, mail file, replicas for one batch | Fixes title/ACL only after a prompt |
| 05 - Export to Registration Text File | Optional export; not part of the normal sequence | No |
| 06 - Install Welcome Page | Welcome screen of bulkreg.nsf (once) | bulkreg.nsf only |
| 08 - Repair Missing Mail Files | Creates missing mail files (needed daily because `MailFileDeferred=1`); type `REPAIR` | **Yes** |
| 09 - Reconcile | Directory vs batches vs mail servers: gaps, duplicates, orphans (`RECON_<run>_*.csv`) | No |
| 10 - Audit Log Maintenance | Exports, verifies, then purges old log documents; type `PURGE` | Log DB only |
| 11 - Batch Manager | State of every batch; `RECOVER` / `RESUME` / `REMAINDER` / `CLOSE <id>` | Batch files only |
| 12 - Remove Duplicates | Removes unregistered full duplicates from `_duplicates.csv`; type `REMOVE` | **Yes** |
| 13 - Recover Users | Checks every user and repairs: mail files, cut-off files, stale batches, replicas; type `RECOVER` | **Yes** |
| 14 - Delete Users | Deletes failed, unregistered users you list; type `DELETEUSERS` | **Yes** |

`DryRun=1` in `bulkreg.ini` makes every agent report only. Each live run asks you to type a word. Create `STOP.txt` in the batch folder (`bulkreg.cmd Stop`) to stop any chunked run cleanly; run the agent again to resume.

---

## 4. First-time setup

Click-by-click detail for every step: `archive/docs/html/BulkReg_Admin_Guide.html` (Part B; written for 4.4.0, still valid for these steps).

| # | Do | Done when |
|---|---|---|
| 1 | **Prerequisites:** admin ID with Editor + roles in the Domino Directory; Registration Authority on the CA (or certifier ID); ID Vault and a Security Settings + policy that assigns it; AdminP allowed to create replicas on all cluster members; backups of `names.nsf` | Confirmed in the change ticket |
| 2 | **Mail folders:** create `mail1 … mailN` (one per 1,000 users) directly under the data directory on **every** cluster member (e.g. `/local/notesdata/mail1`, owned by the Domino OS user) | Folders exist on all 4 servers |
| 3 | **Workstation folders:** copy the kit to `C:\BulkReg\kit`, then `scripts\windows\bulkreg.cmd Init` (creates and restricts `C:\BulkReg\{config,batches,ids,secure,audit,cert}`) | Folders restricted |
| 4 | **Configure:** copy `config\bulkreg.ini` and `config\server_mapping.csv` to `C:\BulkReg\config\` and fill them (section 5). `bulkreg.cmd Check` | No `<PLACEHOLDER>`, `DryRun=1` |
| 5 | **Log database:** create `bulkreg_log.nsf` (template -Blank-) on a server; operators get Author + Create documents, no Delete. Set `LogServer` / `LogDb` | Opens from the workstation |
| 6 | **Tool database:** create `bulkreg.nsf` **locally** on the workstation, locally encrypted, only your admin ID in the ACL | Exists |
| 7 | **Code (Designer):** create the script libraries in this order, each by pasting the whole `.lss` file: `BulkRegCommon`, `BulkRegAgents`, `BulkRegRecover`, `BulkRegDelete`. Then one agent per `lotusscript\AgentNN_*.lss` file, named exactly as in its header (`BulkReg\01 - Preflight Check` …), Shared, *On event > Action menu selection*, Target *None*. Never use `\|` in a name. **Tools > Recompile All LotusScript**, sign the database | Compiles without errors, signed |
| 8 | **First start:** run 00 (log views) and 06 (welcome page) once; accept the execution security alert for your admin ID only | Views and welcome page present |
| 9 | **Pilot:** follow `RUNBOOKS.html`, Runbook 2, step R0 (2 test users, whole sequence) | Both users `REGISTERED`, `IN_VAULT`, `MAILFILE_OK`, `REPLICAS_OK` |

After the pilot, daily work follows `RUNBOOKS.html`.

---

## 5. Configuration

### bulkreg.ini (key settings)

| Key | Set to | Why |
|---|---|---|
| `DryRun` | `1` | Normal state; `0` only for one live run |
| `RegistrationServer`, `DirectoryServer` | your directory master | All registrations run against it |
| `CertifierName` | `/Demo` (your organization) | Users become `Neha Arora/Demo` |
| `HomeServers` | the 2 DC servers | Pool for new users (`HomeServerAssignment=FILL`: up to 2,500 each) |
| `MailClusterServers` | **all 4 members**, exact Domino names | Replicas are requested on every other member; names are unique cluster-wide |
| `ServerOS`, `ServerDataDir` | `LINUX`, `/local/notesdata` | Paths are sent as `mail1/smith.nsf` |
| `MailFileNaming` | `SHORTNAME` | `<shortname>.nsf`; a clash becomes `smith2.nsf` |
| `MailFolderPrefix`, `MailFolderMax`, `MailFilesPerFolder` | `mail`, number of folders created, `1000` | Folder plan of step 2 |
| `MailFileDeferred` | `1` | 03 registers fast without mail files; **08 creates them** (Runbook 2, R8–R9) |
| `MailTemplate` | your mail template | Used by 08 and 13 |
| `BatchSize`, `MailCreateMaxPerRun` | `1000` (or `250` on a slow client) | Short sessions keep the Notes client healthy |
| `DefaultPolicy` / `OrgPolicyAssignsVault` | explicit `*/DirSync-Vault`, or `1` for an organizational policy | Decides the ID Vault |
| `SkipNoInternetAddress`, `DuplicateGuard` | `1`, `1` | Users without an address or second identities are never registered |
| `PartitionCount`, `PartitionIndex` | `1`, `1` | Only change when several machines register in parallel |
| `RecoverCheckReplicas` | `0` | `1` only during reconciliation (Runbook 1) |

After a kit update: `bulkreg.cmd IniCompare` shows missing keys, `bulkreg.cmd IniUpgrade -Yes` adds them with comments. Your values are never changed.

**Last name:** `LastName = <LastNameField> + <LastNameSeparator> + <short name>`, upper case, e.g. JobTitle `SGT ABC XXZ` + `11100OPS` → `SGT ABC XXZ 11100OPS`. `LastNameSeparator=SPACE` gives one blank. Users registered earlier are never renamed.

### server_mapping.csv (which user goes to which home server)

8 columns separated by `;`: `MatchField;MatchPattern;HomeServer;OrgUnit;Policy;Groups;VaultServer;ClusterReplicas`.
- Rules are read **top to bottom, first match wins** (`*` any text, `?` one character, not case-sensitive).
- Empty column = default from `bulkreg.ini`; `-` = none.
- **Last line is the catch-all** `*;*;<server>;;;;;`. With one home server per wave, that line is all you need; change it between waves.
- 01 writes `BulkReg_Preflight_<run>_mapping.txt` with the number of users per rule: check it before every wave.

```
MatchField;MatchPattern;HomeServer;OrgUnit;Policy;Groups;VaultServer;ClusterReplicas
Department;Sales*;DominoADMail/Demo;Sales;-;BR-Sales;;
*;*;DominoADMail/Demo;;;;;
```

Example for the reference cluster, 5,000 users:
```
MailClusterServers=DominoADMail/Demo,DominoADMail2/Demo,DominoADMailDR1/Demo,DominoADMailDR2/Demo
BatchSize=1000   MailFolderMax=5   (mail1..mail5 on all 4 servers)
Wave 1  catch-all  *;*;DominoADMail/Demo;;;;;    -> 3 batches (1000+1000+500)
Wave 2  catch-all  *;*;DominoADMail2/Demo;;;;;   -> 3 batches (1000+1000+500)
```

---

## 6. Upgrade to 4.7.0 (from 4.6.0)

1. Pull the kit: `scripts\windows\BulkReg_SyncFromGitHub.ps1 -DryRun`, then without `-DryRun`.
2. Designer: re-paste, in this order, `BulkRegCommon`, `BulkRegAgents`, `BulkRegRecover`, `BulkRegDelete` (create it if new), and the agent `BulkReg\14 - Delete Users` (new). The other agents changed only in their header comment: re-pasting them is optional.
3. **Tools > Recompile All LotusScript**, re-sign the database.
4. `bulkreg.cmd IniCompare`, then `bulkreg.cmd IniUpgrade -Yes` (adds the `DeleteUser*` keys).
5. `bulkreg.cmd Versions`: every line PASS.
6. Pilot on 2–3 test users: Runbook 1, D6 with `RecoverMaxCreates=10`.

**What is new in 4.7.0:**
- **Agents 08 and 13 never create a mail file that another cluster member still holds**, and never create one while a member does not answer (`HOME_MISSING_COPY_ELSEWHERE`, `MEMBER_UNREACHABLE`). Before, a lost home copy could be replaced by an unrelated empty database.
- **Agent 14 - Delete Users** (failed, unregistered users from a CSV you approve).
- **Cross-cluster mail report** `BulkReg_ClusterReconcile.ps1`; the Linux listing script follows symlinked mail folders.
- Compile fix in `BulkRegDelete` (`Choose` does not exist in LotusScript). All files carry 4.7.0.
- Documentation reduced to this README and `RUNBOOKS.html`.

Full release history: `archive/docs/CHANGELOG.md` and `git log`.

---

## 7. Helper commands (`scripts\windows\bulkreg.cmd <command>`)

| Command | Does |
|---|---|
| `Init` | Creates and restricts the `C:\BulkReg` folders |
| `Check` | Checks configuration and folders |
| `DryRun On` / `DryRun Off` | Sets `DryRun=1` / `0` in `bulkreg.ini` |
| `Batches` | Lists batches: `OPEN`, `STOPPED HALF WAY`, `DONE` |
| `Status [file]`, `Tail` | Summary of an audit CSV, last log lines |
| `Stop` / `Unstop` | Creates / removes `STOP.txt` (clean stop of a running agent) |
| `PurgeSecrets [-IncludeIds] [-Yes]` | Deletes handed-over initial passwords (and ID files) |
| `IniCompare`, `IniUpgrade [-Yes]` | Compares / upgrades `bulkreg.ini` against the kit template |
| `Versions` | Checks that every kit file carries the number in `VERSION` |

---

## 8. Data handling

- Batch files, ID files, passwords, audit logs and reconciliation reports contain personal data or secrets. They live in `C:\BulkReg\` (restricted) and are blocked by `.gitignore`. Never commit or e-mail them.
- Initial passwords in `C:\BulkReg\secure\`: hand over through your secure process, then `bulkreg.cmd PurgeSecrets`.
- Retention (`LogEntryRetentionDays`, `LogAuditRetentionDays`, `AuditFolderRetentionDays`) are defaults: agree them with audit/compliance before running agent 10 live.
- Suspected security incident (unexpected IDs or certificates, a password or ID file outside its folder): `bulkreg.cmd Stop` and call the Domino / security owner. Do not fix it yourself.

---

## 9. Keeping the kit in Git

**Mac (where the kit is edited):** `scripts/mac/sync_to_github.sh` rebuilds `RUNBOOKS.html`, checks for secrets, commits and pushes (`--dry-run` to preview).
**Windows (admin workstation):** `scripts\windows\BulkReg_SyncFromGitHub.ps1 -DryRun`, then without `-DryRun`; it lists the `.lss` files to re-paste into Designer.

**Editing the runbooks:** change `scripts/docs/RUNBOOK-1-check-reconcile-repair.md` or `RUNBOOK-2-daily-operations.md`, then run `python3 scripts/docs/build_runbooks.py` (needs `pip install markdown`). Never edit `RUNBOOKS.html` by hand.
