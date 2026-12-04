# December 2026 reconciliation replay

The Crossref, ORCID, PubMed and reconciliation JSON files are byte copies of the corresponding files under `_data/external/` at [the December 2 refresh commit](https://github.com/reblocke/reblocke.github.io/tree/40d510a25ca0fc4c62cb1030176d384f5cbd888a/_data/external). The original work and education files project the canonical records at that commit onto the fields used to reconcile identities and citations. They include all work and repository targets.

`reviewed_changes.json` contains the December editorial corrections to the projected work records. `reviewed_decisions.yml` captures the field and identity decisions for this replay. These two fixtures pin the reviewed state so that later changes to the live registry can reopen a decision. The [source ledger](../../../maintenance/2026-12-03-metadata-evidence.md) records the evidence for the corrections.

Run `bundle exec ruby scripts/test_december_replay.rb` to test both historical states and all twenty changes to a deposited value. To inspect how today's registry reconciles against the same harvest, run `bundle exec ruby scripts/test_december_replay.rb --current`. Both commands run offline.
