<#
=====================================================================
 BulkReg_ClusterReconcile.ps1 - BulkReg 4.7.0 - cross-cluster mail file reconciliation (READ-ONLY)

 Answers, for EVERY registered user, "is the mail file on ALL members of the mail cluster?" - e.g. 2 servers in
 the DC and 2 in DR - and lists the files on each member that no user owns. Agent 09 only checks the HOME server;
 agent 04 checks replicas per batch; agent 13 (RecoverCheckReplicas=1) per user, but none of them produces one
 user x server matrix with a DC / DR view. This script does, offline, from files the kit already writes:

 Input
   -ReconAll     RECON_<run>_all.csv written by agent 09 - Reconcile (the Domino Directory = the truth:
                 who is registered, home server, mail file path)
   -MailListDir  folder with one maillist_<server>_<time>.csv per cluster member, written ON each server by
                 scripts/linux/bulkreg_list_mailfiles.sh or scripts/windows/BulkReg_ListMailFiles.ps1
                 (the newest list per server is used; lists older than -MaxListAgeHours are flagged)
   -DCServers / -DRServers   the cluster members per site (same names as in MailClusterServers)

 Output (folder -Out, default <MailListDir>\..\reconcile\CLUSTER_<time>\)
   1_matrix.csv          one row per registered user: Y/N/? and size on every member, copies DC / DR, Status, Severity, Remediation
   2_exceptions.csv      only the rows that are not OK (the work list)
   3_orphans.csv         mail files in the numbered BulkReg folders (mail1, mail2 ...) of a member that no Person document uses
   4_server_summary.csv  per member: list file and age, files listed, expected, present, missing, shells, orphans
   summary.txt / report.html   the same in words, with the remediation per status

 LIMITS (read before acting on the result)
   * The lists are FILE lists: they prove that a file with that PATH exists, not that it is a REPLICA (same replica ID)
     of the home copy. Confirm replica IDs with agent 13 (DryRun=1, RecoverCheckReplicas=1) or 04 before you act.
   * A list is a snapshot of one moment; replication and AdminP keep running. Write all lists within the same hour.
   * Sizes of replicas differ normally (deletion stubs, view indexes, compaction). Only large drift is flagged.
   It changes nothing in Domino and nothing in the input files.

 Usage
   .\BulkReg_ClusterReconcile.ps1 -ReconAll C:\BulkReg\reconcile\RECON_20261128-101500_all.csv `
       -MailListDir C:\BulkReg\maillists `
       -DCServers "DominoADMail/Demo","DominoADMail2/Demo" -DRServers "DominoADMailDR1/Demo","DominoADMailDR2/Demo"
   Optional: -Out <folder>  -ShellMaxBytes 1048576  -SizeDriftPct 50  -MaxListAgeHours 24  -OrphanFolderPattern '^mail\d+$'

 Tested with PowerShell 7 on synthetic data only; not run against a real Domino cluster yet. Works with Windows PowerShell 5.1.
=====================================================================
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ReconAll,
    [Parameter(Mandatory = $true)][string]$MailListDir,
    [Parameter(Mandatory = $true)][string[]]$DCServers,
    [Parameter(Mandatory = $true)][string[]]$DRServers,
    [string]$Out,
    [double]$ShellMaxBytes = 1048576,          # same default as RecoverShellMaxBytes (agent 13): smaller = cut-off / empty shell
    [int]$SizeDriftPct = 50,                   # a replica smaller than this % of the home copy is flagged (replication behind)
    [int]$MaxListAgeHours = 24,
    [string]$OrphanFolderPattern = '^mail\d+$' # BulkReg numbered folders only (like agent 09); '^mail\d*$' adds the old "mail" folder
)
$ErrorActionPreference = 'Stop'
$csvOpt = @{ Encoding = "UTF8" }; if ($PSVersionTable.PSVersion.Major -lt 6) { $csvOpt.NoTypeInformation = $true }   # 5.1 adds a #TYPE line otherwise

# ---------- helpers ----------
function Get-SrvKey([string]$s) {
    # CN=DominoADMail/OU=EMEA/O=Demo and DominoADMail/EMEA/Demo -> dominoadmail/emea/demo
    if ([string]::IsNullOrWhiteSpace($s)) { return '' }
    (($s.Trim() -split '/') | ForEach-Object { ($_ -replace '^\s*[A-Za-z]+\s*=\s*', '').Trim() }) -join '/' | ForEach-Object { $_.ToLowerInvariant() }
}
function Get-PathKey([string]$p) {
    # mail1/smith.nsf, MAIL1\Smith.NSF -> mail1\smith.nsf  (relative to the data directory, as Domino stores it)
    if ([string]::IsNullOrWhiteSpace($p)) { return '' }
    $k = $p.Trim().Replace('/', '\').TrimStart('\').ToLowerInvariant()
    if ($k -notmatch '\.n[st]f$') { $k += '.nsf' }
    $k
}
function Format-Bytes([double]$b) {
    if ($b -ge 1GB) { '{0:N1} GB' -f ($b / 1GB) } elseif ($b -ge 1MB) { '{0:N1} MB' -f ($b / 1MB) } else { '{0:N0} KB' -f ($b / 1KB) }
}
function HtmlEnc([string]$s) { [System.Net.WebUtility]::HtmlEncode($s) }

if (-not (Test-Path -LiteralPath $ReconAll -PathType Leaf)) { throw "RECON_<run>_all.csv not found: $ReconAll" }
if (-not (Test-Path -LiteralPath $MailListDir -PathType Container)) { throw "Mail list folder not found: $MailListDir" }

# ---------- cluster members ----------
$members = New-Object System.Collections.Generic.List[object]
foreach ($s in ($DCServers -split ",") | Where-Object { $_.Trim() }) { $members.Add([pscustomobject]@{ Name = $s.Trim(); Key = (Get-SrvKey $s); Site = 'DC' }) }
foreach ($s in ($DRServers -split ",") | Where-Object { $_.Trim() }) { $members.Add([pscustomobject]@{ Name = $s.Trim(); Key = (Get-SrvKey $s); Site = 'DR' }) }
$dupKeys = $members | Group-Object Key | Where-Object Count -gt 1
if ($dupKeys) { throw "A server is listed twice: $($dupKeys.Name -join ', ')" }
if ($members.Count -gt 6) { Write-Warning "$($members.Count) members - a Domino cluster has at most 6." }
$memberByKey = @{}; foreach ($m in $members) { $memberByKey[$m.Key] = $m }

# ---------- mail lists: newest file per server ----------
$inv = @{}        # serverKey -> @{ pathKey = bytes }
$listInfo = @{}   # serverKey -> info object
$csvFiles = Get-ChildItem -LiteralPath $MailListDir -Filter *.csv -File
foreach ($f in $csvFiles) {
    $rows = @(Import-Csv -LiteralPath $f.FullName -Encoding UTF8)
    if ($rows.Count -eq 0) { continue }
    if (-not ($rows[0].PSObject.Properties.Name -contains 'Server') -or -not ($rows[0].PSObject.Properties.Name -contains 'Path')) {
        Write-Warning "Skipped $($f.Name): columns Server and Path are required"; continue
    }
    $sk = Get-SrvKey $rows[0].Server
    if (-not $memberByKey.ContainsKey($sk)) { Write-Verbose "Skipped $($f.Name): $($rows[0].Server) is not a listed cluster member"; continue }
    if ($listInfo.ContainsKey($sk) -and $listInfo[$sk].Written -ge $f.LastWriteTime) { continue }   # keep the newest list
    $h = @{}
    foreach ($r in $rows) {
        if ((Get-SrvKey $r.Server) -ne $sk) { continue }
        $b = 0.0; [void][double]::TryParse([string]$r.Bytes, [ref]$b)
        $h[(Get-PathKey $r.Path)] = $b
    }
    $inv[$sk] = $h
    $listInfo[$sk] = [pscustomobject]@{ File = $f.Name; Written = $f.LastWriteTime; AgeHours = [math]::Round(((Get-Date) - $f.LastWriteTime).TotalHours, 1); Files = $h.Count }
}
$warnings = New-Object System.Collections.Generic.List[string]
foreach ($m in $members) {
    if (-not $inv.ContainsKey($m.Key)) { $warnings.Add("NO LIST for $($m.Name) ($($m.Site)): its column shows '?' - run the listing script on that server.") }
    elseif ($listInfo[$m.Key].AgeHours -gt $MaxListAgeHours) { $warnings.Add("List of $($m.Name) is $($listInfo[$m.Key].AgeHours) h old (> $MaxListAgeHours h): write a fresh one.") }
}
$ages = @($listInfo.Values | ForEach-Object { $_.Written })
if ($ages.Count -gt 1) {
    $spread = (($ages | Measure-Object -Maximum).Maximum - ($ages | Measure-Object -Minimum).Minimum).TotalHours
    if ($spread -gt 2) { $warnings.Add(("The lists were written {0:N1} h apart: replicas created in between show as missing. Write all lists within the same hour." -f $spread)) }
}

# ---------- remediation catalogue (one place, used by every output) ----------
$remedy = [ordered]@{
    'NO_MAIL_ITEM'           = @('Critical', 'Person document is registered but has no MailServer/MailFile. Manual: set both items (agent 09 lists them), then 08.')
    'MISSING_EVERYWHERE'     = @('Critical', 'No copy on any member. Agent 13 (DryRun=1 then 0, RECOVER) or 08 creates it on the home server; then 13 with RecoverCheckReplicas=1 requests the replicas.')
    'HOME_MISSING_COPY_ELSEWHERE' = @('Critical', 'DO NOT run 08/13 for this user: they check only the home server and would create a NEW database (new replica ID). Manual: AdminP Create Replica FROM the member that has the copy TO the home server (same path), or point MailServer at that member. See runbook R3.')
    'HOME_SHELL'             = @('High', 'Home copy is a cut-off/empty shell. Check it is not still being copied; then agent 13 with RepairRemoveEmptyShells=1 replaces it. If a member has a full copy, replicate from there instead (R3).')
    'NO_DR_COPY'             = @('High', 'No copy in DR: the user has no mail if the DC is lost. Agent 13 with RecoverCheckReplicas=1 (DryRun=1 first) requests the missing replicas; check AdminP on the DR servers.')
    'REPLICA_MISSING'        = @('Medium', 'One or more members have no copy. Agent 13 with RecoverCheckReplicas=1 (or 04 for the batch) requests them; AdminP on the destination creates them.')
    'REPLICA_SIZE_DRIFT'     = @('Low', 'A member copy is much smaller than the home copy: replication behind or an interrupted initial copy. Check "show cluster" / Cluster Replicator and the replication history; re-check after the next cycle.')
    'HOME_NOT_IN_CLUSTER'    = @('Info', 'Home server is not a listed cluster member: no replicas expected. Check the HomeServers / MailClusterServers settings if this is unexpected.')
    'UNVERIFIED'             = @('Info', 'At least one member had no list ("?"). Collect the missing list and run again.')
    'OK'                     = @('OK', '')
}

# ---------- directory users (from agent 09) ----------
$recon = @(Import-Csv -LiteralPath $ReconAll -Encoding UTF8)
foreach ($c in 'NoteID', 'FullName', 'Registered', 'Status', 'MailServer', 'MailFile') {
    if ($recon.Count -gt 0 -and -not ($recon[0].PSObject.Properties.Name -contains $c)) { throw "$ReconAll has no column $c - is this RECON_<run>_all.csv of agent 09?" }
}
$referenced = @{}            # "<serverKey>!!<pathKey>" -> NoteID (cluster-home users mark the path on every member)
$matrix = New-Object System.Collections.Generic.List[object]
$notRegistered = 0
foreach ($u in $recon) {
    if ($u.Registered -ne 'Y') { $notRegistered++; continue }
    $homeK = Get-SrvKey $u.MailServer
    $pk = Get-PathKey $u.MailFile
    $row = [ordered]@{ NoteID = $u.NoteID; FullName = $u.FullName; ShortName = $u.ShortName; HomeServer = $u.MailServer; MailFile = $u.MailFile }
    $issues = New-Object System.Collections.Generic.List[string]
    $homeIn = $memberByKey.ContainsKey($homeK)
    if ($homeK -ne '' -and $pk -ne '') {
        if ($homeIn) { foreach ($m in $members) { $referenced["$($m.Key)!!$pk"] = $u.NoteID } } else { $referenced["$homeK!!$pk"] = $u.NoteID }
    }
    $pres = @{}; $size = @{}
    foreach ($m in $members) {
        $col = $m.Site + "_" + (($m.Name -split "/")[0] -replace "^\s*[A-Za-z]+\s*=\s*", "")
        if ($pk -eq '' -or -not $inv.ContainsKey($m.Key)) { $p = '?'; $b = $null }
        elseif ($inv[$m.Key].ContainsKey($pk)) { $p = 'Y'; $b = $inv[$m.Key][$pk] }
        else { $p = 'N'; $b = $null }
        $pres[$m.Key] = $p; $size[$m.Key] = $b
        $row[$col] = $p
        $row[$col + '_MB'] = if ($null -ne $b) { [math]::Round($b / 1MB, 2) } else { '' }
    }
    $dcY = @($members | Where-Object { $_.Site -eq 'DC' -and $pres[$_.Key] -eq 'Y' }).Count
    $drY = @($members | Where-Object { $_.Site -eq 'DR' -and $pres[$_.Key] -eq 'Y' }).Count
    $anyQ = @($members | Where-Object { $pres[$_.Key] -eq '?' }).Count -gt 0
    $missing = @($members | Where-Object { $pres[$_.Key] -eq 'N' } | ForEach-Object { $_.Name })
    $haveIt = @($members | Where-Object { $pres[$_.Key] -eq 'Y' } | ForEach-Object { $_.Name })
    $row['CopiesDC'] = "$dcY/$(@($members | Where-Object Site -eq 'DC').Count)"
    $row['CopiesDR'] = "$drY/$(@($members | Where-Object Site -eq 'DR').Count)"

    if ($u.Status -eq 'REGISTERED_NO_MAILFILE_ITEM' -or $homeK -eq '' -or $pk -eq '') { $issues.Add('NO_MAIL_ITEM') }
    else {
        if (-not $homeIn) { $issues.Add('HOME_NOT_IN_CLUSTER') }
        $homeP = if ($homeIn) { $pres[$homeK] } else { '?' }
        if ($homeIn -and $homeP -eq 'N') {
            if ($haveIt.Count -gt 0) { $issues.Add('HOME_MISSING_COPY_ELSEWHERE') }
            elseif (-not $anyQ) { $issues.Add('MISSING_EVERYWHERE') }
            else { $issues.Add('MISSING_EVERYWHERE') ; $issues.Add('UNVERIFIED') }
        }
        if ($homeIn -and $homeP -eq 'Y' -and $size[$homeK] -lt $ShellMaxBytes) { $issues.Add('HOME_SHELL') }
        if ($homeIn -and $homeP -eq 'Y') {
            $drKnown = @($members | Where-Object { $_.Site -eq 'DR' -and $pres[$_.Key] -ne '?' }).Count
            if ($drY -eq 0 -and $drKnown -gt 0) { $issues.Add('NO_DR_COPY') }
            elseif ($missing.Count -gt 0) { $issues.Add('REPLICA_MISSING') }
            if ($size[$homeK] -ge $ShellMaxBytes) {
                foreach ($m in $members) {
                    if ($m.Key -ne $homeK -and $pres[$m.Key] -eq 'Y' -and $size[$m.Key] -lt ($size[$homeK] * $SizeDriftPct / 100)) { $issues.Add('REPLICA_SIZE_DRIFT'); break }
                }
            }
            if ($anyQ) { $issues.Add('UNVERIFIED') }
        }
        if ($homeIn -and $homeP -eq "?") { $issues.Add("UNVERIFIED") }
    }
    # primary status = the most severe issue, in the order of the catalogue
    $status = 'OK'
    foreach ($k in $remedy.Keys) { if ($issues.Contains($k)) { $status = $k; break } }
    $row['Status'] = $status
    $row['Severity'] = $remedy[$status][0]
    $row['AllIssues'] = ($issues | Select-Object -Unique) -join ' '
    $row['MissingOn'] = $missing -join '; '
    $row['CopyFoundOn'] = $haveIt -join '; '
    $row['Remediation'] = $remedy[$status][1]
    $matrix.Add([pscustomobject]$row)
}

# ---------- orphans per member ----------
$orphans = New-Object System.Collections.Generic.List[object]
foreach ($m in $members) {
    if (-not $inv.ContainsKey($m.Key)) { continue }
    foreach ($pk in $inv[$m.Key].Keys) {
        $folder = ($pk -split '\\')[0]
        if ($pk -notmatch '\\' -or $folder -notmatch $OrphanFolderPattern) { continue }
        if (-not $referenced.ContainsKey("$($m.Key)!!$pk")) {
            $b = $inv[$m.Key][$pk]
            $alsoOn = @($members | Where-Object { $_.Key -ne $m.Key -and $inv.ContainsKey($_.Key) -and $inv[$_.Key].ContainsKey($pk) } | ForEach-Object { $_.Name }) -join '; '
            $orphans.Add([pscustomobject]@{
                Server = $m.Name; Site = $m.Site; MailFile = $pk; SizeMB = [math]::Round($b / 1MB, 2); AlsoOn = $alsoOn
                Recommendation = if ($b -lt $ShellMaxBytes) { 'Empty/cut-off file no Person uses: leftover of a failed run. Verify (open, check title/ACL), then delete with AdminP after approval.' } else { 'Has data but no Person uses it: deleted/renamed user or a path typo. Find the owner (database title, ACL) BEFORE any deletion; never delete without sign-off.' }
            })
        }
    }
}

# ---------- server summary ----------
$expectedPaths = @($matrix | Where-Object { $memberByKey.ContainsKey((Get-SrvKey $_.HomeServer)) -and $_.Status -ne 'NO_MAIL_ITEM' })
$srvSummary = foreach ($m in $members) {
    $has = $inv.ContainsKey($m.Key)
    $present = 0; $miss = 0; $shells = 0
    if ($has) {
        foreach ($r in $expectedPaths) {
            $pk = Get-PathKey $r.MailFile
            if ($inv[$m.Key].ContainsKey($pk)) { $present++; if ($inv[$m.Key][$pk] -lt $ShellMaxBytes) { $shells++ } } else { $miss++ }
        }
    }
    [pscustomobject]@{
        Server = $m.Name; Site = $m.Site
        ListFile = if ($has) { $listInfo[$m.Key].File } else { '(none)' }
        ListAgeHours = if ($has) { $listInfo[$m.Key].AgeHours } else { '' }
        FilesListed = if ($has) { $listInfo[$m.Key].Files } else { '' }
        Expected = $expectedPaths.Count
        Present = if ($has) { $present } else { '?' }
        Missing = if ($has) { $miss } else { '?' }
        Shells = if ($has) { $shells } else { '?' }
        Orphans = @($orphans | Where-Object Server -eq $m.Name).Count
        CoveragePct = if ($has -and $expectedPaths.Count -gt 0) { [math]::Round(100 * $present / $expectedPaths.Count, 1) } else { '' }
    }
}

# ---------- write ----------
if (-not $Out) { $Out = Join-Path (Split-Path -Parent (Resolve-Path -LiteralPath $MailListDir).Path) ("reconcile\CLUSTER_" + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$matrix | Export-Csv -LiteralPath (Join-Path $Out '1_matrix.csv') @csvOpt
@($matrix | Where-Object Status -ne 'OK') | Export-Csv -LiteralPath (Join-Path $Out '2_exceptions.csv') @csvOpt
$orphans | Export-Csv -LiteralPath (Join-Path $Out '3_orphans.csv') @csvOpt
$srvSummary | Export-Csv -LiteralPath (Join-Path $Out '4_server_summary.csv') @csvOpt

$byStatus = $matrix | Group-Object Status | Sort-Object { @($remedy.Keys).IndexOf($_.Name) }
$reg = $matrix.Count
$full = @($matrix | Where-Object Status -eq 'OK').Count
$drAny = @($matrix | Where-Object { $_.CopiesDR -notmatch '^0/' }).Count
$drAll = @($matrix | Where-Object { ($_.CopiesDR -split '/')[0] -eq ($_.CopiesDR -split '/')[1] }).Count
$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine("BulkReg cluster reconciliation  $(Get-Date -Format 'yyyy-MM-dd HH:mm')")
[void]$sb.AppendLine("Source: $(Split-Path -Leaf $ReconAll)   Members: " + (($members | ForEach-Object { "$($_.Name) [$($_.Site)]" }) -join ', '))
[void]$sb.AppendLine("Registered users: $reg   Not registered (not checked here, see agent 09): $notRegistered")
[void]$sb.AppendLine("Complete on all members: $full   With at least one DR copy: $drAny   On every DR member: $drAll   Orphan files: $($orphans.Count)")
[void]$sb.AppendLine('')
[void]$sb.AppendLine('By status (most severe first):')
foreach ($g in $byStatus) { [void]$sb.AppendLine(('{0,7}  {1,-28} {2,-8} {3}' -f $g.Count, $g.Name, $remedy[$g.Name][0], $remedy[$g.Name][1])) }
[void]$sb.AppendLine('')
[void]$sb.AppendLine('Per member:')
foreach ($s in $srvSummary) { [void]$sb.AppendLine(('  {0,-28} {1}  list {2} ({3} h)  expected {4}  present {5}  missing {6}  shells {7}  orphans {8}' -f $s.Server, $s.Site, $s.ListFile, $s.ListAgeHours, $s.Expected, $s.Present, $s.Missing, $s.Shells, $s.Orphans)) }
if ($warnings.Count -gt 0) { [void]$sb.AppendLine(''); [void]$sb.AppendLine('WARNINGS:'); foreach ($w in $warnings) { [void]$sb.AppendLine("  - $w") } }
[void]$sb.AppendLine('')
[void]$sb.AppendLine('File lists prove a PATH exists, not that it is a replica: confirm with agent 13 (DryRun=1, RecoverCheckReplicas=1) before acting.')
[void]$sb.AppendLine("Files: " + (Join-Path $Out "1_matrix.csv") + " | 2_exceptions.csv | 3_orphans.csv | 4_server_summary.csv | report.html")
$sb.ToString() | Set-Content -LiteralPath (Join-Path $Out 'summary.txt') -Encoding UTF8

# ---------- HTML report (self-contained, no external resources) ----------
$sevColor = @{ Critical = '#b42318'; High = '#c4320a'; Medium = '#b54708'; Low = '#475467'; Info = '#344054'; OK = '#027a48' }
$h = New-Object System.Text.StringBuilder
[void]$h.Append(@"
<!doctype html><html><head><meta charset="utf-8"><title>BulkReg Cluster Reconciliation</title>
<style>body{font:14px Segoe UI,Arial,sans-serif;margin:24px;color:#101828}h1{font-size:20px}h2{font-size:16px;margin-top:28px}
table{border-collapse:collapse;margin:8px 0}td,th{border:1px solid #d0d5dd;padding:4px 8px;text-align:left;vertical-align:top}th{background:#f2f4f7}
.k{display:inline-block;margin:0 16px 8px 0;padding:8px 12px;border:1px solid #d0d5dd;border-radius:6px}.k b{display:block;font-size:20px}
.w{background:#fffaeb;border:1px solid #fedf89;padding:8px 12px;border-radius:6px}</style></head><body>
<h1>BulkReg cluster reconciliation</h1><p>$(Get-Date -Format 'yyyy-MM-dd HH:mm') &middot; source $(HtmlEnc (Split-Path -Leaf $ReconAll)) &middot; read-only</p>
<div><span class="k">Registered users<b>$reg</b></span><span class="k">Complete on all members<b>$full</b></span><span class="k">&ge;1 DR copy<b>$drAny</b></span><span class="k">Not OK<b>$($reg - $full)</b></span><span class="k">Orphan files<b>$($orphans.Count)</b></span></div>
"@)
if ($warnings.Count -gt 0) { [void]$h.Append('<div class="w"><b>Warnings</b><ul>' + (($warnings | ForEach-Object { '<li>' + (HtmlEnc $_) + '</li>' }) -join '') + '</ul></div>') }
[void]$h.Append('<h2>Per member</h2><table><tr><th>Server</th><th>Site</th><th>List</th><th>Age h</th><th>Expected</th><th>Present</th><th>Missing</th><th>Shells</th><th>Orphans</th><th>Coverage %</th></tr>')
foreach ($s in $srvSummary) { [void]$h.Append("<tr><td>$(HtmlEnc $s.Server)</td><td>$($s.Site)</td><td>$(HtmlEnc $s.ListFile)</td><td>$($s.ListAgeHours)</td><td>$($s.Expected)</td><td>$($s.Present)</td><td>$($s.Missing)</td><td>$($s.Shells)</td><td>$($s.Orphans)</td><td>$($s.CoveragePct)</td></tr>") }
[void]$h.Append('</table><h2>By status and remediation</h2><table><tr><th>Status</th><th>Severity</th><th>Users</th><th>Remediation</th></tr>')
foreach ($g in $byStatus) { $sv = $remedy[$g.Name][0]; [void]$h.Append("<tr><td>$($g.Name)</td><td style=""color:$($sevColor[$sv]);font-weight:600"">$sv</td><td>$($g.Count)</td><td>$(HtmlEnc $remedy[$g.Name][1])</td></tr>") }
[void]$h.Append('</table><h2>Exceptions (first 500; full list in 2_exceptions.csv)</h2><table><tr><th>Status</th><th>User</th><th>Home</th><th>Mail file</th><th>DC</th><th>DR</th><th>Missing on</th><th>Copy found on</th></tr>')
foreach ($r in @($matrix | Where-Object Status -ne 'OK' | Sort-Object { @($remedy.Keys).IndexOf($_.Status) } | Select-Object -First 500)) {
    [void]$h.Append("<tr><td style=""color:$($sevColor[$r.Severity])"">$($r.Status)</td><td>$(HtmlEnc $r.FullName)</td><td>$(HtmlEnc $r.HomeServer)</td><td>$(HtmlEnc $r.MailFile)</td><td>$($r.CopiesDC)</td><td>$($r.CopiesDR)</td><td>$(HtmlEnc $r.MissingOn)</td><td>$(HtmlEnc $r.CopyFoundOn)</td></tr>")
}
[void]$h.Append('</table><p><i>File lists prove that a path exists, not that it is a replica. Confirm with agent 13 (DryRun=1, RecoverCheckReplicas=1) before acting. Runbook: RUNBOOKS.html, Runbook 1 (appendix F1: statuses).</i></p></body></html>')
$h.ToString() | Set-Content -LiteralPath (Join-Path $Out 'report.html') -Encoding UTF8

Write-Host $sb.ToString()
Write-Host "Report folder: $Out"
