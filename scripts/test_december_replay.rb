#!/usr/bin/env ruby
# frozen_string_literal: true

require_relative "metadata_reconciliation"
require "yaml"

root = File.expand_path("..", __dir__)
fixture = File.join(__dir__, "fixtures/metadata-december-2026")
read = ->(name) { JSON.parse(File.read(File.join(fixture, "#{name}.json"))) }
sources = {
  crossref_records: read.call("crossref_works"),
  orcid_records: read.call("orcid_works"),
  pubmed_records: read.call("pubmed_works")
}
abort "December source counts changed" unless sources.values.map(&:size) == [58, 39, 13]

if ARGV == ["--current"]
  report = MetadataReconciliation.build(
    **sources, work: YAML.safe_load_file(File.join(root, "_data/work.yml")),
    cv: YAML.safe_load_file(File.join(root, "_data/cv.yml")),
    adjudications: MetadataReconciliation.load_adjudications(File.join(root, "_data/metadata_adjudications.yml"))
  )
  puts MetadataReconciliation.stable_pretty_json(report)
  exit
end
abort "Usage: ruby scripts/test_december_replay.rb [--current]" unless ARGV.empty?

def assert_equal(expected, actual, description)
  return if expected == actual
  raise "#{description}: expected #{expected.inspect}, got #{actual.inspect}"
end

# Compare each observation independently of record order or additional provenance.
def fields(records)
  records.flat_map do |row|
    row.fetch("fields").map { |field| [row["id"], row["doi"], row["source"], *field.values_at("field", "canonical", "source")] }
  end.sort_by { |row| row.first(4) }
end

work = read.call("original_work")
cv = read.call("education")
original = read.call("reconciliation")
historical = MetadataReconciliation.build(work: work, cv: cv, **sources.except(:pubmed_records))
conflicts = fields(original.fetch("source_conflicts"))
missing = fields(original.fetch("missing_canonical_fields"))
codes = original.fetch("orcid_candidates").map { |row| row.fetch("put_code") }.sort
assert_equal(21, original.fetch("source_conflicts").size, "historical conflicting records")
assert_equal({"venue" => 18, "title" => 5, "authors" => 2}, conflicts.map { |row| row[3] }.tally, "historical conflicting fields")
assert_equal({"authors" => 8}, missing.map { |row| row[3] }.tally, "historical missing fields")
assert_equal(9, codes.size, "historical ORCID candidate count")
assert_equal(conflicts, fields(historical.fetch("source_conflicts")), "raw conflict replay")
assert_equal(missing, fields(historical.fetch("missing_canonical_fields")), "raw missing-field replay")
assert_equal(codes, historical.fetch("orcid_candidates").map { |row| row["put_code"] }.sort, "raw ORCID replay")

items = work.fetch("items").to_h { |item| [item.fetch("id"), item] }
read.call("reviewed_changes").each do |changes|
  (items[changes.fetch("id")] ||= {}).merge!(changes)
end
args = {work: work.merge("items" => items.values), cv: cv,
        adjudications: MetadataReconciliation.load_adjudications(File.join(fixture, "reviewed_decisions.yml"))}
reviewed = MetadataReconciliation.build(**args, **sources)
expected_acknowledged = conflicts.reject { |row| row[3] == "title" }
assert_equal(expected_acknowledged, fields(reviewed.fetch("acknowledged_differences")), "each reviewed field and both exact values")
%w[source_conflicts missing_canonical_fields orcid_candidates adjudication_issues identifier_conflicts].each do |key|
  assert_equal([], reviewed.fetch(key), "reviewed #{key}")
end
assert_equal(codes, reviewed.fetch("orcid_matches").map { |row| row.fetch("put_code") }.sort, "reviewed ORCID identities")
observations = reviewed.fetch("orcid_metadata_differences").map do |row|
  [row.fetch("record").fetch("put_code"), row.fetch("fields").map { |f| f.fetch("field") }]
end
assert_equal([[141379455, ["title"]], [203326186, ["year"]]], observations.sort, "separate identifier-matched ORCID observations")
expected_targets = {
  141379361 => "education-cu-boulder-bs",
  141379362 => "doi:10.1164/ajrccm-conference.2020.201.1_meetingabstracts.a2439",
  141379363 => "doi:10.1164/ajrccm-conference.2020.201.1_meetingabstracts.a2430",
  141379365 => "abstract:sgim:2020:chief-resident-journal-club",
  141379367 => "doi:10.5664/jcsm.9750",
  141379368 => "doi:10.1164/ajrccm-conference.2022.205.1_meetingabstracts.a4996",
  141379370 => "doi:10.1164/ajrccm-conference.2022.205.1_meetingabstracts.a2889",
  141379373 => "doi:10.1164/ajrccm-conference.2023.207.1_meetingabstracts.a1424",
  141379374 => "doi:10.1164/ajrccm-conference.2023.207.1_meetingabstracts.a6495"
}
targets = reviewed.fetch("orcid_matches").to_h { |r| [r.fetch("record").fetch("put_code"), r.fetch("target_id")] }
assert_equal(expected_targets, targets, "individual ORCID targets")
shuffled = sources.transform_values(&:reverse)
assert_equal(MetadataReconciliation.stable_pretty_json(reviewed),
             MetadataReconciliation.stable_pretty_json(MetadataReconciliation.build(**args, **shuffled)),
             "stable serialization after input reorder")

# Each real exception must reopen independently if its deposited value changes.
args[:adjudications].fetch("fields").each do |decision|
  changed = sources[:crossref_records].map do |row|
    next row unless row["doi"] == decision.fetch("doi")
    row.merge(decision.fetch("field") => "Changed deposited value")
  end
  report = MetadataReconciliation.build(**args, **sources.merge(crossref_records: changed))
  reopened = fields(report.fetch("source_conflicts")).any? do |row|
    row.first(4) == decision.values_at("work_id", "doi", "source", "field")
  end
  assert_equal(true, reopened, "reopen #{decision['work_id']} #{decision['field']}")
end

puts "December replay: 21 conflicting works (18 venue, 5 title, 2 author fields), 8 missing bylines, 9 ORCID candidates."
puts "After curation: 0 unresolved conflicts, 20 acknowledged fields, 0 missing bylines, 9 reviewed ORCID identities."
