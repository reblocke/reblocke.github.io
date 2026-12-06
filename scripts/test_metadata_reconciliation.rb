#!/usr/bin/env ruby
# frozen_string_literal: true

require_relative "metadata_reconciliation"

def assert(condition, message)
  raise message unless condition
end

work = {
  "items" => [
    {
      "id" => "doi:10.1000/typography",
      "doi" => "10.1000/typography",
      "title" => "Hickam's Dictum",
      "authors" => "Locke BW, Brown J",
      "year" => 2024
    },
    {
      "id" => "doi:10.1000/conflict",
      "doi" => "10.1000/conflict",
      "title" => "Canonical title",
      "authors" => "Locke BW et al",
      "venue" => "CHEST",
      "year" => 2025
    }
  ],
  "repositories" => [
    {"id" => "repo:doi", "doi" => "10.1000/repository"},
    {"id" => "repo:pmid", "pmid" => "12345"}
  ]
}
orcid_records = [
  {"put_code" => 1, "doi" => "https://doi.org/10.1000/TYPOGRAPHY"},
  {"put_code" => 2, "doi" => "10.1000/repository"},
  {"put_code" => 3, "pmid" => "PMID: 12345"},
  {"put_code" => 4, "doi" => "10.1000/new"},
  {"put_code" => 5, "title" => "Identifier-free candidate"}
]
crossref_records = [
  {
    "doi" => "10.1000/typography",
    "title" => "Hickam’s dictum.",
    "authors" => "Locke, Brian W.; Brown, Jeanette",
    "venue" => "Journal of Diagnostic Reasoning",
    "year" => 2024
  },
  {
    "doi" => "10.1000/conflict",
    "title" => "Different title",
    "authors" => "Locke, Brian W.; Brown, Jeanette; Smith, Priya",
    "venue" => "Different Journal",
    "year" => 2026
  }
]

result = MetadataReconciliation.build(work: work, orcid_records: orcid_records, crossref_records: crossref_records)
assert(result["orcid_candidates"].map { |record| record["put_code"] } == [4, 5], "represented ORCID records were not suppressed")
assert(result["missing_canonical_fields"].length == 1, "missing canonical field was not isolated")
assert(result["missing_canonical_fields"][0]["fields"].map { |field| field["field"] } == ["venue"], "wrong missing field")
assert(result["source_conflicts"].length == 1, "typographic or author-format noise became a conflict")
assert(result["source_conflicts"][0]["fields"].map { |field| field["field"] } == %w[title venue year], "true conflicts were not preserved")
assert(MetadataReconciliation.equivalent?("venue", "Conference / Journal Series", "Journal Series"), "curated venue enrichment became a conflict")
assert(!MetadataReconciliation.equivalent?("venue", "Journal of Lung Research", "Lung"), "venue substring hid a conflict")
assert(MetadataReconciliation.equivalent?("title", "Anti-obesity methods", "Anti‐obesity methods."), "typographic title variation became a conflict")
assert(
  MetadataReconciliation.equivalent?("title", "Letter: Author Response", "<i>Letter:</i>\n Author Response."),
  "Crossref title markup became a conflict"
)
assert(!MetadataReconciliation.equivalent?("title", "C++ methods", "C methods"), "meaningful scholarly punctuation was erased")
assert(!MetadataReconciliation.authors_equivalent?("Locke BW et al", "Smith, Priya; Locke, Brian W."), "changed first author was hidden")
assert(!MetadataReconciliation.authors_equivalent?("Locke BW, Brown J", "Locke, Brian W.; Smith, Priya"), "changed complete author sequence was hidden")

json = MetadataReconciliation.stable_pretty_json({"items" => [], "metadata" => {}})
assert(json.include?('"items": []'), "empty arrays are not serialized compactly")
assert(json.include?('"metadata": {}'), "empty objects are not serialized compactly")

[
  ["Carr JR, de la Cruz MJ", "Carr, Jason R.; de la Cruz, Maria-José", true],
  ["Lee ABC", "Lee, A.B.C.", true], ["Lee ADC", "Lee, ABC", false],
  ["Lee AB", "Lee, A.C.", false], ["Lee A", "Lee, Ann Beth", true],
  ["Lee AB", "Lee, Ann", true], ["Lee AB", "Lee", true],
  ["Lee A, Lee B", "Lee, Bob; Lee, Adam", false],
  ["Lee A, Smith B", "Lee, Ann", false], ["Lee A, et al.", "Lee, Ann; Smith, Bob", true],
  ["van Damme JS Jr", "van Damme Jr., Jean-Stephen", true],
  ["van Damme JS Jr", "van Damme Sr., Jean-Stephen", false],
  ["Lee AB", "A. LEE, BETH", false], ["Lee A, Kim S", "Lee, Ann; ; Kim, Sam", false],
  ["Reategui Rivera C, Tsai TY", "REATEGUI RIVERA, CHRISTIAN; TSAI, TE-YI", true]
].each do |curated, observed, expected|
  assert(MetadataReconciliation.authors_equivalent?(curated, observed) == expected, "author mismatch for #{curated} / #{observed}")
end
assert(!MetadataReconciliation.equivalent?("title", "p < 5 or p > 9", "p 9"), "semantic inequality erased")
assert(JSON.parse(MetadataReconciliation.stable_pretty_json({"value" => "[  ] and {   }"}))["value"] == "[  ] and {   }", "serialization changed literal evidence")

item = {"id" => "a", "doi" => "10.1000/a", "pmid" => "101", "type" => "abstract", "title" => "Full title", "year" => 2025, "venue" => "Conference"}
other = {"id" => "b", "doi" => "10.1000/b", "pmid" => "102", "type" => "preprint", "title" => "Another work", "year" => 2025}
cross = {"doi" => "10.1000/a", "venue" => "Journal Supplement"}
record = {"put_code" => 20, "doi" => nil, "pmid" => nil, "title" => "Full title", "year" => 2025, "type" => "conference-abstract"}
provenance = {"rationale" => "Reviewed public proceedings.", "evidence" => "https://example.org/proceedings", "reviewed_on" => "2026-12-03"}
decision = provenance.merge("source" => "Crossref", "field" => "venue", "canonical_value" => "Conference",
                            "source_value" => "Journal Supplement", "work_id" => "a", "doi" => "10.1000/a",
                            "canonical_pmid" => "101", "disposition" => "accept_canonical")
identity = provenance.merge(record).merge("target_kind" => "work", "target_id" => "a")
%w[title year type doi pmid].each { |k| identity["target_#{k}"] = item[k] }
replay = lambda do |items: [item, other], crossref: [cross], pubmed: [], orcid: [record], fields: [decision], identities: [identity]|
  MetadataReconciliation.build(work: {"items" => items}, crossref_records: crossref, pubmed_records: pubmed, orcid_records: orcid,
                               adjudications: {"fields" => fields, "orcid" => identities})
end
baseline = replay.call
assert(baseline["acknowledged_differences"].size == 1 && baseline["orcid_matches"].size == 1 && baseline["adjudication_issues"].empty?, "valid exact decisions failed")
[
  {fields: [decision, decision]}, {fields: [decision.merge("surprise" => "typo")]},
  {fields: [decision.merge("source" => "Unknown")]}, {fields: [decision.merge("disposition" => "ignore")]},
  {fields: [decision.merge("reviewed_on" => "2026-02-30")]}, {fields: [decision.merge("evidence" => "")]},
  {fields: [decision.merge("field" => "doi")]}, {fields: [decision.merge("doi" => nil)]}
].each do |args|
  checked = replay.call(**args)
  assert(checked["adjudication_issues"].any? { |r| r["status"] == "invalid" }, "invalid rule unreported: #{args}")
  assert(checked["acknowledged_differences"].empty? && !checked["source_conflicts"].empty?, "invalid rule hid evidence")
end
[
  {items: [item.merge("venue" => "New conference")]}, {crossref: [cross.merge("venue" => "Another supplement")]},
  {items: [item.merge("id" => "moved")]}, {items: [item, item]}, {items: [item.merge("doi" => "10.1000/changed")]},
  {items: [item.merge("pmid" => "199")]},
  {crossref: [cross, cross]}, {crossref: []}
].each do |args|
  checked = replay.call(**args)
  assert(checked["acknowledged_differences"].empty? && checked["adjudication_issues"].any? { |r| r["kind"] == "fields" }, "changed decision still applied: #{args}")
end
also_pubmed = replay.call(pubmed: [cross.merge("pmid" => "101")])
assert(also_pubmed["source_conflicts"].map { |r| r["source"] } == ["PubMed"], "Crossref waiver suppressed PubMed")
pubrule = decision.merge("source" => "PubMed", "source_pmid" => "101")
pubsource = cross.merge("pmid" => "101")
assert(replay.call(fields: [pubrule], pubmed: [pubsource])["acknowledged_differences"].map { |r| r["source"] } == ["PubMed"], "exact PubMed exception failed")
changed_pmids = replay.call(fields: [pubrule], items: [item.merge("pmid" => "105")], pubmed: [pubsource.merge("pmid" => "105")])
assert(changed_pmids["acknowledged_differences"].empty? && !changed_pmids["adjudication_issues"].empty?, "changed PubMed identifiers inherited waiver")

[
  {orcid: [record.merge("year" => 2024)]}, {orcid: [record.merge("type" => "preprint")]},
  {orcid: [record.merge("doi" => item["doi"])]}, {orcid: [record.merge("pmid" => "102")]},
  {orcid: [record, record]}, {items: [item, item]}, {items: [other]},
  {items: [item.merge("title" => "Reassigned title")]}, {items: [item.merge("pmid" => "555")]},
  {items: [item, other.merge("title" => item["title"], "year" => 2024)]},
  {identities: [identity, identity]}, {identities: [identity.merge("target_kind" => "invalid")]}
].each do |args|
  checked = replay.call(**args)
  assert(checked["orcid_matches"].empty? && !checked["orcid_candidates"].empty?, "ORCID mapping hid changed identity: #{args}")
  assert(checked["adjudication_issues"].any? { |r| r["kind"] == "orcid" }, "ORCID mapping issue missing: #{args}")
end
possible = replay.call(identities: [], orcid: [record.merge("year" => 2024)])
assert(possible["orcid_candidates"].length == 1 && possible["possible_matches"].first["targets"].first["id"] == "a", "title-only candidate disappeared")
assert(possible["possible_matches"].first["targets"].first["same_year"] == false, "different-year suggestion mislabeled")
unknown_code = record.merge("doi" => item["doi"], "put_code" => nil)
assert(replay.call(identities: [], orcid: [unknown_code])["identifier_conflicts"].size == 1, "invalid ORCID put code disappeared")
conflicting_id = record.merge("doi" => item["doi"], "pmid" => other["pmid"])
assert(replay.call(identities: [], orcid: [conflicting_id])["identifier_conflicts"].size == 1, "cross-linked ORCID identifiers accepted without review")
misversion = record.merge("doi" => other["doi"], "type" => "journal-article")
assert(replay.call(identities: [], orcid: [misversion])["orcid_candidates"] == [misversion], "version collision hidden")
mistyped_doi = record.merge("doi" => item["doi"], "title" => "Unrelated title", "year" => 2021)
mistyped = replay.call(identities: [], orcid: [mistyped_doi])
assert(mistyped["orcid_candidates"] == [mistyped_doi] &&
  mistyped["identifier_conflicts"].first.fetch("targets").first.fetch("title") == item["title"], "compound ORCID identity contradiction lost")
simple_variant = mistyped_doi.merge("title" => "FULL TITLE.")
single = replay.call(identities: [], orcid: [simple_variant])
assert(single["identifier_conflicts"].empty?, "ORCID title formatting and date basis became a compound contradiction")
assert(single["orcid_metadata_differences"].first["fields"] == [{"field" => "year", "canonical" => 2025, "source" => 2021}], "one-field ORCID observation disappeared")

orcid_field = decision.merge("source" => "ORCID", "field" => "year", "canonical_value" => 2025,
                             "source_value" => 2021, "source_put_code" => 20, "source_pmid" => nil)
review = ->(observed, curated = item) {
  replay.call(items: [curated, other], crossref: [], fields: [orcid_field], orcid: [observed], identities: [])
}
confirmed = review.call(simple_variant)
assert(confirmed["acknowledged_differences"].first&.dig("record") == simple_variant &&
  confirmed["orcid_metadata_differences"].empty? && confirmed["adjudication_issues"].empty?, "exact ORCID field decision failed")
[["year", 2020], ["put_code", 21], ["pmid", "101"], ["doi", other["doi"]], ["title", "different work"]].each do |k, v|
  stale = review.call(simple_variant.merge(k => v))
  assert(stale["acknowledged_differences"].empty? && !stale["adjudication_issues"].empty?, "changed ORCID #{k} inherited decision")
end
assert(review.call(simple_variant, item.merge("year" => 2026))["acknowledged_differences"].empty?, "changed canonical year inherited decision")
collision = review.call(simple_variant.merge("pmid" => other["pmid"]))
assert(collision["acknowledged_differences"].empty? && !collision["identifier_conflicts"].empty?, "ORCID rule hid identity collision")

journal = item.merge("venue" => "Clin Infect Dis")
pm = {"pmid" => "101", "doi" => item["doi"], "title" => item["title"], "venue" => "Clinical Infectious Diseases",
      "venue_abbreviation" => "Clin Infect Dis", "pubdate" => "2026 Jan", "epubdate" => "2025 Sep 16"}
pmcheck = lambda do |p, records = [journal, other]|
  replay.call(items: records, crossref: [], fields: [], orcid: [], identities: [], pubmed: [p])
end
[pm, pm.merge("doi" => nil), pm.merge("pubdate" => "Online ahead of print", "epubdate" => nil)].each do |p|
  checked = pmcheck.call(p)
  assert(checked["source_conflicts"].empty? && checked["identifier_conflicts"].empty?, "PubMed format or unavailable year manufactured a conflict")
end
[pm.merge("doi" => other["doi"]), pm.merge("pmid" => "888"), pm.merge("doi" => "10.1000/changed"), pm.merge("pmid" => "alphabet")].each do |p|
  assert(pmcheck.call(p)["identifier_conflicts"].size == 1, "PubMed identifier collision lost: #{p}")
end
changed_pub = pm.merge("title" => "Full...", "venue" => "Different Journal", "venue_abbreviation" => "Diff J",
                       "pubdate" => "2027", "epubdate" => "2026 Nov")
discrepancies = pmcheck.call(changed_pub)["source_conflicts"].first["fields"]
assert(discrepancies.map { |f| f["field"] } == %w[title venue year], "truncated article title, changed journal or year lost")
assert(discrepancies.last["source"] == changed_pub.slice("pubdate", "epubdate"), "raw PubMed dates lost")

require "tempfile"
Tempfile.create do |tmp|
  tmp.write("fields: []\nfields: []\n")
  tmp.close
  begin
    MetadataReconciliation.load_adjudications(tmp.path)
    raise "duplicate YAML key overwrote evidence"
  rescue ArgumentError => e
    raise unless e.message.include?("Duplicate YAML mapping key")
  end
end

puts "Metadata reconciliation tests passed."
