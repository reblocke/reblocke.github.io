# Implementation ticket: December 2026 scholarly metadata remediation

This ticket records the original request. The [evidence ledger](2026-12-03-metadata-evidence.md) documents the subsequent citation review. PR #32 records implementation results and CI.
**Repository:** reblocke/reblocke.github.io (public; default branch `master`).  
**Objective:** make the monthly review report discriminate genuine changes to the scholarly record from known differences in citation representation. Correct incomplete citations, preserve author order and publication type, and retain review-gated publishing.

## 1. Evidence and starting point

- [Automated PR #21](https://github.com/reblocke/reblocke.github.io/pull/21), December 2, 2026 snapshot, head `40d510a25ca0fc4c62cb1030176d384f5cbd888a`; base reviewed `cc599abf41ee0adcf3127d209f4858a65300110a`.
- [Pinned reconciliation JSON](https://github.com/reblocke/reblocke.github.io/blob/40d510a25ca0fc4c62cb1030176d384f5cbd888a/_data/external/reconciliation.generated.json), [Crossref](https://github.com/reblocke/reblocke.github.io/blob/40d510a25ca0fc4c62cb1030176d384f5cbd888a/_data/external/crossref_works.generated.json), [ORCID](https://github.com/reblocke/reblocke.github.io/blob/40d510a25ca0fc4c62cb1030176d384f5cbd888a/_data/external/orcid_works.generated.json), [PubMed](https://github.com/reblocke/reblocke.github.io/blob/40d510a25ca0fc4c62cb1030176d384f5cbd888a/_data/external/pubmed_works.generated.json), [refresh summary](https://github.com/reblocke/reblocke.github.io/blob/40d510a25ca0fc4c62cb1030176d384f5cbd888a/_data/external/refresh_summary.generated.json).
- [Refresh run 46819772108](https://github.com/reblocke/reblocke.github.io/actions/runs/46819772108) reported success; [Site run 46819907146](https://github.com/reblocke/reblocke.github.io/actions/runs/46819907146) reported `action_required` (not a passing check). Establish actual cause and obtain passing exact-head evidence; never bypass approval or branch protection.
- Snapshot: 21 conflicting records / 25 fields (18 venue, five title, two authors; four records have both title and venue), eight missing author lists, nine ORCID candidates. Of the nine candidates, seven are already in work.yml, one in CV education, and one lacks a verified canonical match. All 30 added Crossref DOIs and four added PMIDs are already represented in the curated work registry; snapshot contains 58 Crossref, 39 ORCID, and 13 PubMed records. The 13 captured PubMed records had no observed DOI discrepancy against their matching canonical PMIDs in the review. The stale master report (five conflicts, one missing record, 14 ORCID candidates) is not the December baseline.
- Start with AGENTS.md, README.md, _data/work.yml, _data/cv.yml, scripts/metadata_reconciliation.rb, scripts/test_metadata_reconciliation.rb, scripts/refresh_external_metadata.rb, scripts/generate_indexes.rb, scripts/validate_site_data.rb, bin/check, .github/workflows/refresh-metadata.yml, and site citation templates. Inspect current master and PR state before modifying; never force-overwrite newer editorial changes. The bot branch is mutable and force-updated: preserve the pinned evidence locally, preferably via git fetch of the exact SHA and git show. Do not assume the current PR head equals the reviewed head. If newer evidence differs, report it separately and adjudicate rather than reverting it.

## 2. Canonical citation edits

Make edits in _data/work.yml, not generated files. Preserve IDs, year, citation type, author order, selected flags, presentation status (including ATS 2020 cancellation and ERS presenter credit), summaries, relationships, repository links, and editorial order unless independently supported. A published meeting abstract is not a peer-reviewed full journal article. Do not create duplicate records for a meeting and its publication supplement.

### 2.1 Replace five shortened titles

Use the complete publisher title; title case can follow local house style without deleting substantive words. Crossref values below are captured evidence, not a substitute for verifying the DOI landing page. Verify each exact title and retain a source-to-change ledger.

| DOI | Current canonical title | Published title as captured |
|---|---|---|
| [10.1016/j.chest.2024.06.149](https://doi.org/10.1016/j.chest.2024.06.149) | Low research-burden study of immersive virtual reality feasibility in ICU | A LOW RESEARCH-BURDEN STUDY TO ASSESS FEASIBILITY AND INTEREST IN IMMERSIVE VIRTUAL REALITY IN THE INTENSIVE CARE UNIT |
| [10.1164/ajrccm-conference.2024.209.1_meetingabstracts.a4916](https://doi.org/10.1164/ajrccm-conference.2024.209.1_meetingabstracts.a4916) | Determinants of serum bicarbonate performance for identifying hypercapnia | Determinants of the Performance of Serum Bicarbonate for Identification of Hypercapnia From Health Record Data |
| [10.1164/ajrccm.2025.211.abstracts.a2683](https://doi.org/10.1164/ajrccm.2025.211.abstracts.a2683) | In silico estimation of transcutaneous CO2 sensor performance | In Silico Estimation of the Performance of Transcutaneous CO2 Sensors for Detecting Hypercapnia in Newly Admitted Inpatients |
| [10.1164/ajrccm.2025.211.abstracts.a5624](https://doi.org/10.1164/ajrccm.2025.211.abstracts.a5624) | Enhancing intern leadership of inpatient emergencies | Enhancing Intern Leadership of Inpatient Emergencies: Evaluating the Impact of a Seminar Addressing Team Dynamics |
| [10.1164/ajrccm.2025.211.abstracts.a6391](https://doi.org/10.1164/ajrccm.2025.211.abstracts.a6391) | Central versus peripheral location of pulmonary embolism in asplenic patients | Central Versus Peripheral Location of Pulmonary Embolism in Asplenic Patients: Implications for Chronic Thromboembolic Pulmonary Hypertension (CTEPH) Development |

### 2.2 Complete eight missing author lists

The proposed Vancouver-style strings below are derived from the captured source and are not independently publisher-verified. Resolve each DOI and verify published names, initials, compound surnames, and order. If a source cannot be verified, leave the uncertain field unchanged and list the blocker rather than guessing. In particular verify Reategui Rivera (or the publisher's hyphenated spelling) and Gabriel's initials on the VR abstract; do not copy names from a different publication.

| DOI | Proposed canonical authors | Captured Crossref author string |
|---|---|---|
| [10.1016/j.chest.2024.06.149](https://doi.org/10.1016/j.chest.2024.06.149) | Locke BW, Reategui Rivera C, Tsai TY, Gabriel A, Finkelstein J | LOCKE, BRIAN W; REATEGUI RIVERA, CHRISTIAN; TSAI, TE-YI; GABRIEL, AILEEN; FINKELSTEIN, JOSEPH |
| [10.1016/j.chest.2024.06.3377](https://doi.org/10.1016/j.chest.2024.06.3377) | Anderson-Bell D, Locke BW | ANDERSON-BELL, DUSTIN; LOCKE, BRIAN W |
| [10.1016/j.chest.2025.07.3877](https://doi.org/10.1016/j.chest.2025.07.3877) | Anderson-Bell D, Locke BW | ANDERSON-BELL, DUSTIN; LOCKE, BRIAN W |
| [10.1164/ajrccm-conference.2024.209.1_meetingabstracts.a4916](https://doi.org/10.1164/ajrccm-conference.2024.209.1_meetingabstracts.a4916) | Locke BW, Richards W, Brown JP, Gouripeddi R, Sundar KM | Locke, B.W.; Richards, W.; Brown, J.P.; Gouripeddi, R.; Sundar, K.M. |
| [10.1164/ajrccm.2025.211.abstracts.a2683](https://doi.org/10.1164/ajrccm.2025.211.abstracts.a2683) | Anderson-Bell D, Locke BW, Gouripeddi R, Richards W | Anderson-Bell, D.; Locke, B.W.; Gouripeddi, R.; Richards, W. |
| [10.1164/ajrccm.2025.211.abstracts.a5624](https://doi.org/10.1164/ajrccm.2025.211.abstracts.a5624) | Ryden AG, Krauspe E, Patel S, Wayne R, Davis M, Locke BW | Ryden, A.G.; Krauspe, E.; Patel, S.; Wayne, R.; Davis, M.; Locke, B.W. |
| [10.1164/ajrccm.2025.211.abstracts.a6391](https://doi.org/10.1164/ajrccm.2025.211.abstracts.a6391) | White D, Raif KE, Locke BW, Dodson MW | White, D.; Raif, K.E.; Locke, B.W.; Dodson, M.W. |
| [10.1164/ajrccm.2025.211.abstracts.a7426](https://doi.org/10.1164/ajrccm.2025.211.abstracts.a7426) | Locke BW, Madsen M, Gibson M, Brown SM, Peltan ID | Locke, B.W.; Madsen, M.; Gibson, M.; Brown, S.M.; Peltan, I.D. |

### 2.3 Preserve 18 conference venues

All 18 discrepancies reflect meeting name versus proceedings journal or session label. Keep the current human-facing venue; do not replace it with a session title or reclassify the item as a journal article. A separate optional bibliographic venue or session field is acceptable only if it has a defined public display need and the renderer/export/schema contracts are tested. For this PR prefer explicit adjudication over an unnecessary schema migration.

| DOI | Canonical venue (retain) | Captured Crossref value |
|---|---|---|
| `10.1093/ajrccm/aamag162.1058` | American Thoracic Society International Conference | American Journal of Respiratory and Critical Care Medicine |
| `10.1093/ajrccm/aamag162.2740` | American Thoracic Society International Conference | American Journal of Respiratory and Critical Care Medicine |
| `10.1093/ajrccm/aamag162.4637` | American Thoracic Society International Conference | American Journal of Respiratory and Critical Care Medicine |
| `10.1093/ajrccm/aamag162.4737` | American Thoracic Society International Conference | American Journal of Respiratory and Critical Care Medicine |
| `10.1093/ajrccm/aamag162.6420` | American Thoracic Society International Conference | American Journal of Respiratory and Critical Care Medicine |
| `10.1093/ajrccm/aamag162.939` | American Thoracic Society International Conference | American Journal of Respiratory and Critical Care Medicine |
| `10.1164/ajrccm-conference.2020.201.1_meetingabstracts.a2430` | American Thoracic Society International Conference | A69. SRN: CLINICAL AND PHYSIOLOGICAL INSIGHTS INTO THE MANAGEMENT OF SDB |
| `10.1164/ajrccm-conference.2020.201.1_meetingabstracts.a2439` | American Thoracic Society International Conference | A69. SRN: CLINICAL AND PHYSIOLOGICAL INSIGHTS INTO THE MANAGEMENT OF SDB |
| `10.1164/ajrccm-conference.2022.205.1_meetingabstracts.a2889` | American Thoracic Society International Conference | B43. ICU MANAGEMENT |
| `10.1164/ajrccm-conference.2022.205.1_meetingabstracts.a4996` | American Thoracic Society International Conference | C110. BRIDGING THE GAPS: SLEEP, NIV, PULMONARY DISEASE, AND COMORBIDITIES |
| `10.1164/ajrccm-conference.2023.207.1_meetingabstracts.a1424` | American Thoracic Society International Conference | A36. SLEEP-RELATED HEALTH SERVICES RESEARCH |
| `10.1164/ajrccm-conference.2023.207.1_meetingabstracts.a6495` | American Thoracic Society International Conference | D30. INTEGRATING OSA AND COMORBIDITIES FOR EFFECTIVE THERAPIES |
| `10.1164/ajrccm-conference.2024.209.1_meetingabstracts.a4916` | American Thoracic Society International Conference | B108. BREATHE EASY: NAVIGATING THE WORLD OF VENTILATORY DISORDERS |
| `10.1164/ajrccm.2025.211.abstracts.a2683` | American Thoracic Society International Conference | American Journal of Respiratory and Critical Care Medicine |
| `10.1164/ajrccm.2025.211.abstracts.a5624` | American Thoracic Society International Conference | American Journal of Respiratory and Critical Care Medicine |
| `10.1164/ajrccm.2025.211.abstracts.a6391` | American Thoracic Society International Conference | American Journal of Respiratory and Critical Care Medicine |
| `10.1164/ajrccm.2025.211.abstracts.a7426` | American Thoracic Society International Conference | American Journal of Respiratory and Critical Care Medicine |
| `10.1183/13993003.congress-2026.pa5421` | ERS Congress; European Respiratory Journal 68(Suppl 70):PA5421 | Clinical respiratory physiology, exercise and functional imaging |

### 2.4 Preserve both CHEST author lists

Crossref has malformed family fields (e.g. W. LOCKE, M. CIRULIS, GRE ELLIOTT). Confirm the exact bylines against publisher or reliable bibliographic sources. Do not propagate malformed names to the public CV. Retain the reviewed canonical order unless the primary source shows an actual error; if so document and correct the error. Record each source discrepancy narrowly.

| DOI | Canonical authors (retain subject to verification) | Captured Crossref authors |
|---|---|---|
| [10.1016/j.chest.2023.07.3871](https://doi.org/10.1016/j.chest.2023.07.3871) | Locke BW, Scarpato B, Bledsoe J, Knox D, Conner K, Stoddard G, Cirulis MM, Elliott CG, Dodson MW | W. LOCKE, BRIAN; SCARPATO, BRITTANY; BLEDSOE, JOSEPH; KNOX, DANIEL; CONNER, KAREN; STODDARD, GREGORY; M. CIRULIS, MEGHAN; GRE ELLIOTT, C; DODSON, MARK W |
| [10.1016/j.chest.2023.07.3976](https://doi.org/10.1016/j.chest.2023.07.3976) | Fenger C, Barker J, Creveling P, Tang W, Flis A, Park K, Rosenbluth J, Locke BW, Brown JP | FENGER, CASEY; BARKER, JAMES; CREVELING, POLLY; TANG, WILLIAM; FLIS, ALEXANDRA; PARK, KEVIN; ROSENBLUTH, JEFFREY; W. LOCKE, BRIAN; BROWN, JEANETTE P |

## 3. ORCID identity reconciliation

Seven identifier-free scholarly work entries are represented; the 2009 honors thesis is in the CV education record. Add durable put-code-to-canonical-target adjudications with evidence for those eight. Do not fabricate DOIs, PMIDs, or new publication records. A title-and-year match may suggest an identity but is not sufficient to auto-accept ambiguous matches, conflicting identifiers, multiple targets, or versions (e.g. preprint versus final article). Prefer user-approved explicit identity mapping; show unmatched and possible-match candidates separately. Do not modify ORCID remotely.

| ORCID put code | Year | Title | Expected disposition / target |
|---|---:|---|---|
| 141379361 | 2009 | Named entity recognition: Adapting to microblogging | education record in _data/cv.yml (locate exact stable ID; retain the existing thesis link) |
| 141379362 | 2020 | The Effect of OSA Severity and CPAP Adherence on Weight Regain After Bariatric Surgery | doi:10.1164/ajrccm-conference.2020.201.1_meetingabstracts.a2439 |
| 141379363 | 2020 | Spectrum of Central Sleep Apnea at an Academic Sleep Center Between 2016-2018 and Treatment Responses to CPAP vs. Adaptive Servo Ventilation | doi:10.1164/ajrccm-conference.2020.201.1_meetingabstracts.a2430 |
| 141379365 | 2020 | LEARNER PERCEPTIONS OF A NOVEL APPROACH TO CHIEF RESIDENT-LED JOURNAL CLUB IN THE ERA OF CLINICAL PRACTICE GUIDELINES | UNRESOLVED — look for primary conference citation; no automatic addition |
| 141379367 | 2022 | Electronic health record--derived outcomes in obstructive sleep apnea managed with positive airway pressure tracking systems | doi:10.5664/jcsm.9750 |
| 141379368 | 2022 | Changes in Bicarbonate in Patients at Risk for Obesity Hypoventilation Undergoing Bariatric Surgery | doi:10.1164/ajrccm-conference.2022.205.1_meetingabstracts.a4996 |
| 141379370 | 2022 | Common Methods of Identifying Hypercapnic Respiratory Failure Produce Meaningfully Different Cohorts | doi:10.1164/ajrccm-conference.2022.205.1_meetingabstracts.a2889 |
| 141379373 | 2023 | Trajectory of Bicarbonate With CPAP Usage Across the Spectrum of Obesity Related Hypoventilation | doi:10.1164/ajrccm-conference.2023.207.1_meetingabstracts.a1424 |
| 141379374 | 2023 | Test Performance of Serum Bicarbonate in Identifying Hypercapnia Across Settings and Diseases | doi:10.1164/ajrccm-conference.2023.207.1_meetingabstracts.a6495 |

For 141379365 (2020 journal club), inspect accessible historical CV/source material if available and appropriate, and independently verify meeting, abstract title, authors and type. Do not disclose private CV material or add it without a public citation and user-authorized scope. If not established, keep it as one unresolved candidate and record the exact missing evidence. Do not turn lack of evidence into a rejection or false resolution.

## 4. Improve reconciliation and provenance

### 4.1 Persist reviewed decisions

Introduce a human-maintained `_data/metadata_adjudications.yml` (or a justified equivalent) with a documented, validated schema. For field differences record normalized DOI and stable work ID, source, exact observed source value, exact observed canonical value, field, disposition, rationale, evidence locator, and review date. Bind approved exceptions to both values: changed source or canonical value, changed target/identifier, unknown or duplicate key, or missing target must invalidate the decision and surface for review. No global ignore-by-field, DOI-wide suppression, generic case-folded substring matches, or suppression of new title, author-order, initial, year, or identifier conflicts. Formatting normalization may handle known punctuation/spacing equivalence but must preserve semantically meaningful punctuation. Record ORCID decisions with put code, observed title/year/type and identifiers, target kind and stable ID, evidence and rationale; reopen when material identity inputs change. Validate decisions and report invalid/stale/unused entries explicitly. Distinguish acknowledged differences, unresolved conflicts, and possible matches in machine-readable output; preserve raw source values and avoid hiding them behind an aggregate zero.

The existing author comparator checks ordered families only (and allows et al. prefix); add comparison of available given-name initials while permitting a source to supply additional initials when one side lacks them. Different known initials, reversed order, omitted author in a complete byline, same surname/different initials, multiword surnames, hyphenated names, suffixes, and malformed deposits require targeted tests. Avoid treating a missing initial as a known contradiction or indiscriminately repairing source names. Preserve existing safe punctuation normalization and tests.

### 4.2 PubMed consistency

Pass PubMed records into reconciliation. Match by normalized PMID and/or DOI; report a DOI mismatch for a known PMID, PMID mismatch for known DOI when represented, and conflicting identity evidence instead of choosing silently. Treat missing identifiers/fields as unavailable, not contradictory. Reconcile title, venue and bibliographic dates where supported; distinguish publication-online versus issue dates and journal abbreviations. Do not mistake metadata format differences for errors. Preserve independent source attribution. PubMed summary currently has no author list; do not infer one. Test a valid PMID and DOI match and mismatched/cross-linked identifiers, an absent DOI, abbreviated title/venue, and date ambiguity. Report any newly discovered discrepancy rather than forcing a zero.

### 4.3 Publication discovery

Current retrieval enumerates DOI/PMID from canonical work and ORCID, not independent author searches. Add a separate review-only discovery path (preferably a bounded opt-in pilot if implementation would otherwise expand scope). Use ORCID and verified author identity, PubMed author/affiliation query with bounded incremental date window, and targeted Crossref author/ORCID queries where useful. Candidate evidence must include source record ID, author/affiliation match rationale, dates and identifiers; distinguish publication/index dates, preprint/versions, ambiguous names, and duplicates. No automated inclusion or removal, no private data, no assumption that same-name hits are authored by this person. Handle pagination, rate limits, partial responses, auth failures, and retries without manufacturing deletions or zero conflicts; retain last-known-good records with explicit stale/failed-source status where applicable. Network access stays in review refresh only; deterministic tests/build are offline. If independent search requires unavailable credentials or is not robustly implementable in this change, document the exact limitation and open a scoped follow-up; do not claim comprehensive discovery.

### 4.4 Add the newly released ASCEND-MA protocol preprint

[JMIR preprint 118261](https://preprints.jmir.org/preprint/118261) and [NCT07804095](https://clinicaltrials.gov/study/NCT07804095) are public identifiers supplied for the planned addition; the December registry has no ASCEND-MA item. Verify that the public JMIR page is live, confirm full title, byline/order, posted date, actual assigned DOI (if present), status and stable URL. Verify registry cross-link identity. Add a single curated preprint record under the existing schema and preserve trial registration chronology. Do not describe a preprint as peer-reviewed or imply trial results; do not infer unpublished protocol changes or private repositories. Use only verified public information. If the page is inaccessible or metadata incomplete, report the blocker and defer the entry rather than inventing a citation. No unrelated projects or research claims are to be changed.

### 4.5 PR reporting

Update .github/workflows/refresh-metadata.yml so the existing automation PR body reflects the latest validated summary (e.g. gh pr edit --body-file with robust quoting); retain historic comments as appropriate and link to previous evidence. Include explicit source counts, candidate/unresolved/acknowledged counts, source failures or stale inputs and build evidence. Never deploy from automation or overwrite editorial files; no broadened permissions, credentials, automatic merge, or branch-protection changes. Review why Site CI reported action_required and obtain actual check results, not an assumed failure cause. The bot branch is overwritten on refresh, so keep implementation and tickets on the dedicated Codex branch.

## 5. Acceptance tests and validation

1. Before editing, independently reproduce or inspect the pinned snapshot and count 21 record conflicts / 25 field conflicts (18/5/2), eight missing authors, nine ORCID candidates. Use a network-free December replay fixture from the captured snapshots and the pinned canonical registry (full pinned files or minimal lossless projection with source SHA/provenance and count assertions). Test raw pre-adjudication counts as well as resulting accepted/unresolved/missing counts; avoid relying on live APIs in tests.
2. Add regression cases to scripts/test_metadata_reconciliation.rb or a focused test module called by bin/check: all 18 venue adjudications, two author adjudications, five corrected titles, eight added authors, seven title/year ORCID matches plus CV thesis mapping, journal club remains candidate unless verified. Use actual snapshot values for regression; separately add synthetic negatives that mutate a single field, move/duplicate target, change identifier, author initials or order, insert same-title different-year/version, mutate source venue/canonical value, and simulate unrecognized sources/partial failures. Every true conflict must still surface. Test deterministic stable ordering and serialization. Ensure no broad exceptions suppress future changes.
3. Target for pinned December replay after verified edits: zero **unadjudicated** original conflicts, zero missing authors for those eight where publisher evidence supports addition, at most one unresolved original ORCID candidate. Count accepted venue and author discrepancies separately (18 + 2) unless primary evidence changes a disposition. Do not hard-code counts into production logic or force targets by dropping evidence. If verification is blocked, keep exact rows unresolved and report deviations. New PubMed/discovery issues are outside these historical targets; report separately.
4. Verify source snapshots remain intact (no hand edits of harvested fields); derive reconciliation output via the reconciler. Regenerate all dependent artifacts using the repository's existing generator, not manual edits. Document the exact replay command/entry point; live refresh, if run, should be in a safe local branch or workflow, not via direct publication. Do not drop newly curated master changes or resurrect stale generated snapshots. Keep the distinction between pinned regression evidence and latest publication artifacts.
5. Run `bundle exec ruby scripts/test_metadata_reconciliation.rb`, `bundle exec ruby scripts/generate_indexes.rb --write`, `JEKYLL_ENV=production bin/check`, and `git diff --check` using the repository's documented Ruby/Bundler toolchain. Verify regenerated JSON/CSV/llms.txt and rendered Work/CV/publications views: no duplicate IDs/DOIs, abstract vs journal article type intact, author order, exact title, citation links, statuses, six canonical routes and existing indexability invariants preserved. Include targeted built-output assertions for changed records and the preprint only if verified. Ensure this maintenance ticket is excluded from the Jekyll build as existing _config.yml specifies. Inspect public diff for secrets, restricted data, private repo names, or other prohibited contents.
6. Record before/after reconciliation counts, field-by-field decisions, source URLs and access dates, commands/results, exact commit SHA, and CI run links. For any checks not run, report the reason. Passing deterministic checks do not establish completeness of public publication discovery. CI approval required is not a pass.

## 6. Delivery

Use this ticket PR's branch as the implementation branch (or if it has diverged, propose a fresh dedicated branch/PR referencing this one). Inspect and integrate current master safely; do not force-push or reset unrelated changes. Organize commits by curated citation changes, adjudication/reconciliation/tests, and workflow/discovery improvements as appropriate. Update the PR description with actual implementation evidence and remaining blockers. Keep as draft pending review, do not merge, dispatch a write-enabled refresh, or deploy automatically. Once the implementation is approved and merged by the maintainer, regenerate PR #21 from updated master using the normal review workflow, re-evaluate current source changes, and obtain passing exact-head CI before any later merge. No modification of the private CV repository or external ORCID record is authorized by this public website ticket.
