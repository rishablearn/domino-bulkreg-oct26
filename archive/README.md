# Archive (reference only)

Not part of the current kit. Current documents: `README.md` and `RUNBOOKS.html` in the kit root.
Links inside these files may point to their old locations.

| Folder | Content | Why archived |
|---|---|---|
| `docs/CHANGELOG.md` | Release history up to 4.7.0 | History; the current release is summarised in `README.md` section 6 |
| `docs/CHANGES-4.0-to-4.3.0.md`, `docs/DEPLOY-4.4.0.md`, `docs/DEPLOY-4.5.0.md`, `docs/DEPLOY-4.6.0.md` | Upgrade notes of older releases | Superseded by `README.md` section 6 |
| `docs/PLAYBOOK-post-deploy-4.5.0.md`, `docs/GUIDE-merge-to-single-machine.md` | Two-machine operation and the merge to one machine (4.5.0) | One-time work, done |
| `docs/GUIDE-reconcile-duplicates.md`, `docs/SOP-recover-failed-users.md`, `docs/SOP-delete-failed-users.md`, `docs/RUNBOOK-cluster-reconciliation.md` | Procedures for agents 09/12/13/14 and the cluster review findings | Merged into `RUNBOOKS.html` (Runbook 1 and its appendix) |
| `docs/html/` | HTML versions of the above, the Admin Guide and the duplicate clean-up checklist | `BulkReg_Admin_Guide.html` is still the click-by-click setup reference (Part B), written for 4.4.0 |
| `docs/admin-guide-source/` | `content.js` + `build_html.js` that build the Admin Guide (`node build_html.js out.html`) | Guide not maintained any more |
| `scripts/windows/BulkReg_CollectEvidence.ps1`, `BulkReg_CompareMachines.ps1`, `BulkReg_MergeFromMachine.ps1` | Two-machine evidence, comparison and merge helpers (4.5.0) | Merge done; single machine now |
| `scripts/split_repo.sh` | One-time split of the old repository | Done |
| `linux-server-mode/` | Running BulkReg on a Linux server | Retired before 4.0 |
| `retired/Agent07_CreateMailFiles.lss` | Agent 07 | Replaced by 08 in 4.2.0 |
