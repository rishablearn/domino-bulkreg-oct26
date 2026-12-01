# BulkReg 4.7.0 – Bulk registration of DirSync users in HCL Domino (ID Vault)

Run from the **HCL Domino Administrator client on Windows** · Domino 14.x · mail servers on RHEL or Windows.

**Two documents, nothing else to read:**

| Document | Use it for |
|---|---|
| **`README.md`** (this file) | What the kit is, first-time setup, upgrade, configuration, agents, scripts |
| **`RUNBOOKS.html`** | Operations, step by step. **Runbook 2:** every working day (register users, daily/weekly/monthly checks). **Runbook 1:** check, reconcile and repair when something is wrong |

Older guides, deployment notes, the release history and retired scripts are in `archive/` (see `archive/README.md`). They are kept for reference only.

> **Status (2026-11-30):** the jump database has updated a real `bulkreg.nsf` from 4.6.0 to 4.7.0 on Domino (CHECK, UPDATE, ini merge, agents moved into the five submenus). That import **compiles** every library and agent of the kit, so the 4.7.0 code compiles on Domino. The agents themselves have **not yet run in production**: do the pilot (Setup, step 10) before any production batch, and Runbook 2 W3 P1–P6 before any live run of agent 15.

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
lotusscript/   BulkRegCommon, BulkRegAgents, BulkRegRecover, BulkRegDelete, BulkRegDeprov, BulkRegIdInv   (script libraries: all code)
               Agent00 ... Agent16                           (one-line agents: Use + Call BR_Run...)
lotusscript/jump/  BulkRegUpdate + JumpAgent_UpdateFromKit  code of the jump database BulkReg_Update.nsf (DXL updater)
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

## 3. Agents (bulkreg.nsf > Actions menu, five BulkReg submenus)

| Submenu (Actions) | Agent | What it does | Changes Domino? |
|---|---|---|---|
| BulkReg 1. Setup | 00 - Set Up Log Database | Creates the views of `bulkreg_log.nsf` (database owner, once) | Log DB design only |
| BulkReg 1. Setup | 06 - Install Welcome Page | Welcome screen of bulkreg.nsf (once) | bulkreg.nsf only |
| BulkReg 2. Register users | 01 - Preflight Check | Checks environment, mapping and candidates; writes the mail folders to create | No |
| BulkReg 2. Register users | 02 - Build Batch | Writes `BATCH-<id>.csv` + summary for review | No |
| BulkReg 2. Register users | 03 - Register Batch | Registers the `Include=Y` rows of a reviewed batch (dry run first, type the batch ID) | **Yes** |
| BulkReg 2. Register users | 04 - Verify Registration and Vault | Registration, vault, mail file, replicas for one batch | Fixes title/ACL only after a prompt |
| BulkReg 2. Register users | 08 - Repair Missing Mail Files | Creates missing mail files (needed daily because `MailFileDeferred=1`); type `REPAIR` | **Yes** |
| BulkReg 3. Check and repair | 09 - Reconcile | Directory vs batches vs mail servers: gaps, duplicates, orphans (`RECON_<run>_*.csv`) | No |
| BulkReg 3. Check and repair | 11 - Batch Manager | State of every batch; `RECOVER` / `RESUME` / `REMAINDER` / `CLOSE <id>` | Batch files only |
| BulkReg 3. Check and repair | 12 - Remove Duplicates | Removes unregistered full duplicates from `_duplicates.csv`; type `REMOVE` | **Yes** |
| BulkReg 3. Check and repair | 13 - Recover Users | Checks every user and repairs: mail files, cut-off files, stale batches, replicas; type `RECOVER` | **Yes** |
| BulkReg 3. Check and repair | 16 - ID Inventory | **Read-only** report of duplicate and problem Notes IDs: ID files grouped by person (any NoteID), all Person documents, every name of a person asked in the vault, optional comparison with an AD export (in AD, disabled, missing); `IDINV_<run>.csv` with a category per user (Runbook 1, D10) | No |
| BulkReg 4. Remove users | 14 - Delete Users | Deletes failed, unregistered users you list; type `DELETEUSERS` | **Yes** |
| BulkReg 4. Remove users | 15 - Deprovision AD Leavers | Registered users deleted in AD: disable (deny group), delete after a grace period, reinstate if back; type `DEPROVISION` | **Yes** |
| BulkReg 5. Maintenance | 05 - Export to Registration Text File | Optional export; not part of the normal sequence | No |
| BulkReg 5. Maintenance | 10 - Audit Log Maintenance | Exports, verifies, then purges old log documents; type `PURGE` | Log DB only |

The agents are grouped in **five submenus** of the Actions menu (at most five agents each), so every agent stays visible; the jump database moves existing agents into them (section 6.2).

`DryRun=1` in `bulkreg.ini` makes every agent report only. Each live run asks you to type a word. Create `STOP.txt` in the batch folder (`bulkreg.cmd Stop`) to stop any chunked run cleanly; run the agent again to resume.

---

## 4. First-time setup

Click-by-click detail for every step: `archive/docs/html/BulkReg_Admin_Guide.html` (Part B; written for 4.4.0, still valid for these steps).

| # | Do | Done when |
|---|---|---|
| 1 | **Prerequisites:** admin ID with Editor + roles in the Domino Directory; Registration Authority on the CA (or certifier ID); ID Vault and a Security Settings + policy that assigns it; AdminP allowed to create replicas on all cluster members; backups of `names.nsf` | Confirmed in the change ticket |
| 2 | **Mail folders:** create `mail1 … mailN` (one per 1,000 users) directly under the data directory on **every** cluster member (e.g. `/local/notesdata/mail1`, owned by the Domino OS user) | Folders exist on all 4 servers |
| 3 | **Get the kit and the working folders:** put the kit in `C:\BulkReg\kit` (section 4.1), then in an **elevated** PowerShell run `C:\BulkReg\kit\scripts\windows\bulkreg.cmd Init`: it creates and restricts `C:\BulkReg\{config,batches,ids,secure,audit,cert}` and copies the two config templates to `C:\BulkReg\config\` | `C:\BulkReg\kit\VERSION` exists; folders restricted |
| 4 | **Configure:** edit `C:\BulkReg\config\bulkreg.ini` and `C:\BulkReg\config\server_mapping.csv` (copied there by Init; section 5). Never edit the copies in the kit folder. `bulkreg.cmd Check` | No `<PLACEHOLDER>`, `DryRun=1` |
| 5 | **Log database:** create `bulkreg_log.nsf` (template -Blank-) on a server; operators get Author + Create documents, no Delete. Set `LogServer` / `LogDb` | Opens from the workstation |
| 6 | **Tool database:** create an **empty** `bulkreg.nsf` **locally** on the workstation (File > Application > New, template *-Blank-*), locally encrypted, only your admin ID in the ACL. Do not add any code to it | Exists, empty |
| 7 | **Jump database (once):** create `BulkReg_Update.nsf` as in section 6.1. This is the **only** code you ever paste: its own library and agent | Exists, signed |
| 8 | **Install all code through DXL:** jump database > Actions > *BulkReg Update\Update from kit* > **1. CHECK**, then **2. UPDATE** (section 6.2). It sees the empty `bulkreg.nsf`, asks you to confirm a **first install**, and installs every library and agent of the kit (format taken from its own library and agent), compiles and signs them | Report says UPDATE DONE |
| 9 | **First start:** in `bulkreg.nsf` run 00 (log views) and 06 (welcome page) once; accept the execution security alert for your admin ID only. Then jump database **1. CHECK** again: it must report the audit database form and 8 views present | Views and welcome page present |
| 10 | **Pilot:** follow `RUNBOOKS.html`, Runbook 2, step R0 (2 test users, whole sequence) | Both users `REGISTERED`, `IN_VAULT`, `MAILFILE_OK`, `REPLICAS_OK` |

After the pilot, daily work follows `RUNBOOKS.html`.

### 4.1 Where everything goes

**Get the kit onto the Windows workstation (once)**, into `C:\BulkReg\kit`:

- **With Git for Windows (recommended, needed for the sync script later):** in PowerShell (normal, not elevated):
  ```
  git clone https://github.com/<org-or-user>/<repo>.git C:\BulkReg\kit
  ```
  Use your repository's URL (on the Mac: `git remote -v`). Afterwards `C:\BulkReg\kit\VERSION` must exist.
- **Without Git:** on GitHub, *Code > Download ZIP*, extract it and rename the extracted folder so that `C:\BulkReg\kit\VERSION` exists (not `C:\BulkReg\kit\<repo>-main\VERSION`). The sync script then cannot update it: download a new ZIP for each release.

| Folder / file | What it is | Who writes it |
|---|---|---|
| `C:\BulkReg\kit\` | The kit: code (`lotusscript\`), templates (`config\`), scripts, `README.md`, `RUNBOOKS.html` | Git / the sync script only. Never edit or keep data here |
| `C:\BulkReg\config\bulkreg.ini`, `server_mapping.csv` | **Your live configuration** (all settings) | You; Init copies the templates once; the jump database adds new keys |
| `C:\BulkReg\batches\`, `ids\`, `secure\`, `cert\` | Batch files, ID files, initial passwords, certifier | The agents (restricted folders) |
| `C:\BulkReg\audit\`, `reconcile\`, `update\`, `maillists\` | Run folders, reports, jump database runs, mail-file lists from the servers | The agents, the jump database, you |
| `bulkreg.nsf` (local Notes data directory) | The tool database: code only | The jump database (from `C:\BulkReg\kit\lotusscript\*.lss`) |
| `BulkReg_Update.nsf` (local Notes data directory) | The jump database | You, once (section 6.1) |
| `bulkreg_log.nsf` (on a server) | The audit database | The agents and the jump database |

**Which code goes where**

| Kit file | Goes to | How |
|---|---|---|
| `C:\BulkReg\kit\lotusscript\jump\BulkRegUpdate.lss` | Library **`BulkRegUpdate`** in `BulkReg_Update.nsf` | Pasted by you, once (6.1 step 2) |
| `C:\BulkReg\kit\lotusscript\jump\JumpAgent_UpdateFromKit.lss` | Agent **`BulkReg Update\Update from kit`** in `BulkReg_Update.nsf` | Pasted by you, once (6.1 step 3) |
| `C:\BulkReg\kit\lotusscript\BulkReg*.lss`, `Agent*.lss` | Libraries and agents in `bulkreg.nsf` | **Never pasted**: the jump database reads them from the kit folder you give it and imports them |
| `C:\BulkReg\kit\config\bulkreg.ini`, `server_mapping.csv` | `C:\BulkReg\config\` | Copied once by `bulkreg.cmd Init`; later only new keys, by the jump database |
| `C:\BulkReg\kit\scripts\linux\bulkreg_list_mailfiles.sh` | Each RHEL mail server (any folder, e.g. the Domino user's home) | Copied by you (scp/WinSCP), `chmod 755` (Runbook 1, A6) |
| `C:\BulkReg\kit\scripts\windows\*` | Stays in the kit | Run from there (`bulkreg.cmd`, sync, cluster report) |

**How to paste a `.lss` file:** open it in **Notepad**, Ctrl+A, Ctrl+C. In Designer click inside the LotusScript editor, Ctrl+A, Ctrl+V, Ctrl+S. Designer puts Options, Declarations and every Sub/Function in place by itself.

**Already have a `bulkreg.nsf`** (built by hand with an earlier release, agents and libraries already in it)? Skip step 6 and keep it: step 7 (jump database), then step 8 updates it in place. All configuration is in `bulkreg.ini`, and the database holds only code and its welcome page, so nothing else is lost (the last-used ini path is kept in `notes.ini`). See section 6.2, "Existing bulkreg.nsf".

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
| `ShortNameUnique`, `ShortNameUniqueFormat` | `SUFFIX`, `{short}{n}` | A short name that belongs to **another, proven different person** (registered, and both Person documents have a different `objectGUID`) becomes unique (`102939ops` → `102939ops2`; review `WARN:SHORTNAME_MADE_UNIQUE` in the batch). Without that proof (e.g. an old copy without `objectGUID`), and for the same address, GUID or name, it stays a duplicate: nobody is registered twice. Needs `DuplicateGuard=1` |
| `MailFolderPrefix`, `MailFolderMax`, `MailFilesPerFolder` | `mail`, number of folders created, `1000` | Folder plan of step 2 |
| `MailFileDeferred` | `1` | 03 registers fast without mail files; **08 creates them** (Runbook 2, R8–R9) |
| `MailTemplate` | your mail template | Used by 08 and 13 |
| `BatchSize`, `MailCreateMaxPerRun` | `1000` (or `250` on a slow client) | Short sessions keep the Notes client healthy |
| `DefaultPolicy` / `OrgPolicyAssignsVault` | explicit `*/DirSync-Vault`, or `1` for an organizational policy | Decides the ID Vault |
| `SkipNoInternetAddress`, `DuplicateGuard` | `1`, `1` | Users without an address or second identities are never registered |
| `PartitionCount`, `PartitionIndex` | `1`, `1` | Only change when several machines register in parallel |
| `RecoverCheckReplicas` | `0` | `1` only during reconciliation (Runbook 1) |

### Users deleted in Active Directory (agent 15)

DirSync does not delete **registered** users when their AD account is deleted (HCL 14.5); it marks them at its next full resync. Agent 15 reads only those Domino-side marks (it never connects to AD) and works in two stages:

| Stage | What happens | Reversible |
|---|---|---|
| **DISABLE** (first run after the AD deletion) | Name added to `DeprovDenyGroup` (Deny List only, in *Not access server* on every server); Person document marked `BRDeprovState=DISABLED` | Yes: automatically if the user is back in AD, or by hand |
| **DELETE** (after `DeprovGraceDays`, default 30) | AdminP Delete User: Person document, group memberships, **mail file on every replica** (`DeprovMailAction=2`), ID in the vault **marked inactive** (`DeprovVaultAction=0`); the name stays in the deny group | No: backups only |

**Safeguards:** dry run first and the word `DEPROVISION`; a **mass-change brake** (`DeprovStopPercent=2`: if more than 2 % of registered DirSync users look deleted at once, nothing is changed); a grace period with automatic reinstatement; a re-check of every user right before each change; caps per run; only users that BulkReg itself registered (`DeprovRequireBulkRegRecord=1`), so a Domino-native account that looks the same is never touched; the deny group must be of type Deny List only; `DeprovProtectGroup` for service accounts, administrators and legal hold; no flat or ambiguous names; no mail path shared with another Person document; a DXL snapshot before every change.

**Before the first live run:** DirSync's own *"Create Admin Delete request for registered Domino users upon Active Directory delete"* must stay **No**. Mail deletion needs **legal/compliance approval**. The detection rule must be **piloted** on test accounts (the default is based on a Domino 11 community report, not on HCL documentation). Steps: `RUNBOOKS.html`, Runbook 2, W3.

**Unique short names and DirSync (pilot check):** DirSync maps AD's `sAMAccountName` to the Person document's `ShortName`. HCL does not document whether a later full resync writes the AD value back over a short name that registration made unique. In the pilot, register one user whose short name was made unique, wait for the next full DirSync resync and check the Person document's `ShortName`. If DirSync reverted it, set `ShortNameUnique=OFF` and resolve such clashes in AD instead. Agent 16 still matches these users to AD by `objectGUID` or mail.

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

## 6. Updating bulkreg.nsf: the jump database (DXL)

Every release is installed by one agent in a small separate database, **BulkReg_Update.nsf** (the "jump" database). It reads the kit folder, imports every library and agent into `bulkreg.nsf` through **DXL**, compiles and signs them, and adds the new keys to your `bulkreg.ini`. No pasting in Designer.

### 6.1 Create the jump database (once)

| # | Do |
|---|---|
| 1 | File > Application > New: `BulkReg_Update.nsf`, **local**, template *-Blank-*. ACL: your admin ID **Manager**, -Default- **No Access**. |
| 2 | Open `BulkReg_Update.nsf` in **Domino Designer**. Code > Script Libraries > **New LotusScript Library**, name **`BulkRegUpdate`**. Open `C:\BulkReg\kit\lotusscript\jump\BulkRegUpdate.lss` in Notepad, Ctrl+A, Ctrl+C; in Designer click in the editor, Ctrl+A, Ctrl+V, Ctrl+S. |
| 3 | Code > Agents > **New Agent**, name **`BulkReg Update\Update from kit`**: Shared, LotusScript, *On event > Action menu selection*, Target *None*. Paste `C:\BulkReg\kit\lotusscript\jump\JumpAgent_UpdateFromKit.lss` the same way, Ctrl+S. |
| 4 | Sign the database with your admin ID (the ID that also signs `bulkreg.nsf`). |

The jump database only changes when `lotusscript\jump\` changes (then repeat steps 2–4). Its library and agent are also the DXL templates for a first install, so keep their names and the agent settings (Shared, Action menu selection, Target None) exactly as above.

### 6.2 Every release (example: 4.6.0 → 4.7.0)

| # | Do | Result |
|---|---|---|
| 1 | Pull the kit: `scripts\windows\BulkReg_SyncFromGitHub.ps1 -DryRun`, then without `-DryRun`. Close Designer; no BulkReg agent running. | Kit folder current |
| 2 | Jump database > Actions > **BulkReg Update\Update from kit** > **1. CHECK**. Give the kit folder, your live `bulkreg.ini`, `bulkreg.nsf` and an output folder (remembered next time). | *CHECK OK*: every element imports and compiles on a **scratch copy**; nothing changed. The message also shows whether the audit database is usable |
| 3 | Run it again > **2. UPDATE**. After the scratch test the agent shows a short confirmation (how many elements are replaced, which are new); type `UPDATE` (any case) in its field and click **OK**. Cancel, or any other word, changes nothing and says so. | Design backup `bulkreg_backup_<run>.nsf`, all libraries and agents imported, compiled, signed and verified |
| 4 | In the same run, answer **Yes** to the bulkreg.ini question. | Missing keys added with their comments; your values unchanged (backup `bulkreg.ini.bak.<run>`, read-back check) |
| 5 | Close and reopen `bulkreg.nsf`: the **Actions** menu shows the five submenus *BulkReg 1. Setup … 5. Maintenance*. `bulkreg.cmd Versions`. Run *BulkReg 1. Setup > 06 - Install Welcome Page* once (the welcome page shows the new menu names only after this). | Every line PASS |
| 6 | Pilot the release: Runbook 1, D6 with `RecoverMaxCreates=10`; agent 15: Runbook 2, W3, P1–P6. | — |

**How it stays safe:** the kit's DXL is built from each element's **own** DXL exported from `bulkreg.nsf` (only the code is replaced: agent trigger and target stay as they are; a new element copies a sibling; on a first install into an empty `bulkreg.nsf`, the jump database's own library and agent are the templates). Nothing is ever pasted into `bulkreg.nsf`. Everything is first imported into a **scratch copy**: any import or compile error stops the run before `bulkreg.nsf` is touched. A design backup comes next, then the real import (libraries first, in dependency order), signing with your ID and a check that every element exists. DXL files, importer logs and a report stay in `C:\BulkReg\update\<run>\`. Only `lotusscript\*.lss` is imported (never `archive\` or `jump\`), and only into a database that contains `BulkRegCommon` or is completely empty (first install, which you confirm).

**Existing bulkreg.nsf, built by hand or with an older release:** just run CHECK and UPDATE against it.
- Elements are matched by name **ignoring case, extra blanks, any alias and the menu part** (`01 -  Preflight Check|pf` and `BulkReg\01 - Preflight Check` are both agent 01). Libraries are replaced in place. Missing libraries and agents (for example 12–15 on a 4.5 database) are created.
- **Agents get the kit's names**, one Actions submenu per category (section 3). An agent whose current name differs (for example `01 - Preflight Check`) is imported under the kit name (`BulkReg 2. Register users\01 - Preflight Check`); its old note is then removed, only when the new agent exists. The confirmation says how many agents move; the old ones stay in the design backup. No duplicates remain in the Actions menu.
- An element that exists but holds **no code** (empty, or never saved after a compile error) is replaced too, with a sibling's DXL as the template.
- Every agent's trigger and target are set to **Action menu selection / Target None**, copied from the jump database's own agent. This also repairs agents saved with Designer's default target *All selected documents*.
- A database that has `BulkReg\…` agents but no `BulkRegCommon` library (an older naming) is accepted after you confirm it.
- After the import, agents in the BulkReg menu that are **not in the kit** (retired or renamed in an older release, e.g. `BulkReg\07 - Create Mail Files`) are listed; they are removed **only if you answer Yes** and stay in the design backup.
- Its ACL, local encryption and welcome page are kept (only design elements of the kit are imported).

**The audit database is part of every run:** the jump agent opens the separate audit (central log) database named by `LogServer` / `LogDb` in your `bulkreg.ini`. **UPDATE** and **bulkreg.ini only** refuse to start (nothing changed) unless it opens with at least **Author** access. Every run, CHECK included, is recorded there in the agents' own format: one **Run** document (tool `Update`, status, summary, kit version, run folder) in view *1. Runs*, and one **Entry** per report line in *8. Full log* (warnings and errors also in *6. Problems*). It also checks that the form `BRLogEntry` and the 8 BulkReg views exist and tells you to run *00 - Set Up Log Database* if any is missing.

**bulkreg.ini is never rebuilt:** only keys that your file lacks are inserted, each after the key that precedes it in the kit template, with the template's comment. Every existing line stays as it is. The same logic as `bulkreg.cmd IniUpgrade -Yes`; *3. bulkreg.ini only* runs just this step.

**If something goes wrong:** every message is explained in `RUNBOOKS.html`, Runbook 2, section U, "If it fails". A failed CHECK leaves the scratch copy for diagnosis and changes nothing. A failed UPDATE names the element; the design before the run is in `bulkreg_backup_<run>.nsf` (Designer: *Replace Design* from it, or rename it to `bulkreg.nsf`). Manual paste in Designer still works as before.

> **Verified on Domino (2026-11-30):** CHECK and UPDATE of an existing, hand-built `bulkreg.nsf` (4.6.0 → 4.7.0): an empty library refilled, 2 libraries and 2 agents created, 15 agents moved into the category submenus, all 20 elements compiled, signed and verified; 17 missing ini keys added; every run recorded in the audit database on the server. HCL documents the importer options used (`CompileLotusScript`, `DesignImportOption=6`, `NotesDatabase.Sign`) but not the DXL layout of LotusScript, so the scratch test always comes first. Still to verify on your side: the first install into an **empty** `bulkreg.nsf` (section 4, step 8) has not been run yet.

**What is new in 4.7.0:**
- **Agents 08 and 13 never create a mail file that another cluster member still holds**, and never create one while a member does not answer (`HOME_MISSING_COPY_ELSEWHERE`, `MEMBER_UNREACHABLE`). Before, a lost home copy could be replaced by an unrelated empty database.
- **Agent 14 - Delete Users** (failed, unregistered users from a CSV you approve).
- **Agent 15 - Deprovision AD Leavers** (registered users deleted in AD: disable, grace period, delete; section 5).
- **Unique short names** (`ShortNameUnique=SUFFIX`): 01/02/05 give a user whose short name belongs to another, **proven** different person (different `objectGUID`) a unique one (`{short}{n}`); without proof it stays a duplicate. 03 uses the reviewed short name of the batch and re-checks the final name against registered users (also those registered earlier in the run). Mail file, constructed address and ID file follow it; ID files are also found by NoteID, so an earlier attempt under another short name is still caught.
- **Agent 16 - ID Inventory** (read-only): finds duplicate ID files, second IDs in the vault and users without a usable ID, which 09 cannot see; what to do per user: Runbook 1, D10.
- **Jump database `BulkReg_Update.nsf`**: updates `bulkreg.nsf` through DXL (scratch test, backup, import, compile, sign) and adds new `bulkreg.ini` keys in place (section 6). It needs the audit database and records every run there.
- **Audit database:** successful deletions, disables and reinstatements (agents 12, 14, 15) are now always recorded as Audit documents; before, the default `LogDbAudit=CHANGES` left them in the local CSV only. 13's mail and replica changes count as changes.
- Agent 12 now passes vault action 2 (`VAULT_RETAIN`) as its comment always intended; it passed 0, which HCL documents as "mark inactive". The audit folder of agents 14 and 15 is now labelled `DRYRUN` / `LIVE-PRODUCTION` instead of `READ-ONLY`.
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
- **Audit database** (`bulkreg_log.nsf`, `LogServer` / `LogDb`): on a server, operators Author + Create documents, **no Delete**; every agent stops before doing anything if it cannot be opened. It receives one Run document per run and the audit rows chosen by `LogDbAudit` (default `CHANGES`). Since 4.7.0 every row of agents 12, 14 and 15 (users removed, deleted, disabled, reinstated) is recorded whatever `LogDbAudit` says, and so is every run of the jump database (section 6). The local audit CSV of each run always has every row.
- Retention (`LogEntryRetentionDays`, `LogAuditRetentionDays`, `AuditFolderRetentionDays`) are defaults: agree them with audit/compliance before running agent 10 live.
- Suspected security incident (unexpected IDs or certificates, a password or ID file outside its folder): `bulkreg.cmd Stop` and call the Domino / security owner. Do not fix it yourself.

---

## 9. Keeping the kit in Git

**Mac (where the kit is edited):** `scripts/mac/sync_to_github.sh` rebuilds `RUNBOOKS.html`, checks for secrets, commits and pushes (`--dry-run` to preview).
**Windows (admin workstation):** `scripts\windows\BulkReg_SyncFromGitHub.ps1 -DryRun`, then without `-DryRun`; it lists the changed `.lss` files; install them with the jump database (section 6.2) - not by pasting into Designer.

**Editing the runbooks:** change `scripts/docs/RUNBOOK-1-check-reconcile-repair.md` or `RUNBOOK-2-daily-operations.md`, then run `python3 scripts/docs/build_runbooks.py` (needs `pip install markdown`). Never edit `RUNBOOKS.html` by hand.
