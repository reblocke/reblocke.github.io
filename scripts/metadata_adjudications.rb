# frozen_string_literal: true

require "date"
require "yaml"

module MetadataReconciliation
  # Reject repeated YAML mapping keys before Psych can silently overwrite a decision.
  def self.load_adjudications(path)
    content = File.read(path)
    inspect_keys = lambda do |node|
      if node.is_a?(Psych::Nodes::Mapping)
        names = node.children.each_slice(2).map { |key, _| key.value }
        raise ArgumentError, "Duplicate YAML mapping key in #{path}" unless names.uniq == names
      end
      Array(node.children).each { |child| inspect_keys.call(child) }
    end
    inspect_keys.call(Psych.parse_stream(content))
    YAML.safe_load(content, permitted_classes: [Date])
  end

  class Adjudications
    attr_reader :issues, :orcids

    FIELD_KEYS = %w[work_id doi source field canonical_value source_value disposition rationale evidence reviewed_on].freeze
    ORCID_KEYS = %w[put_code title year type doi pmid target_kind target_id target_title target_year target_type target_doi target_pmid rationale evidence reviewed_on].freeze
    FINGERPRINT = %w[title year type doi pmid].freeze

    def initialize(data, targets, sources)
      @targets = targets
      @sources = sources
      @issues = []
      @fields = {}
      @orcids = {}
      @pending = {}
      @mapped_codes = []
      unless data.is_a?(Hash)
        issue("file", data, "invalid", "expected a mapping")
        return
      end
      (data.keys - %w[fields orcid]).each { |key| issue("file", key, "invalid", "unknown section") }
      read_rows(data, "fields") { |row| [row["source"], row["work_id"], row["field"], row["source_put_code"]] }
      read_rows(data, "orcid") { |row| row["put_code"].to_s }
    end

    def mapped_code?(code)
      @mapped_codes.include?(code.to_s)
    end

    def field(source, work, name, put_code = nil)
      @fields[[source, work["id"], name, put_code]]
    end

    def use(row)
      @pending.delete(row)
      row
    end

    def finish
      @pending.each { |row, kind| issue(kind, row, "unused", "no corresponding discrepancy or unique source identity") }
      @issues.sort_by { |entry| [entry["kind"], entry["status"], entry["reason"], entry["decision"].to_s] }
    end

    private

    def issue(kind, row, status, reason)
      @issues << {"kind" => kind, "status" => status, "reason" => reason, "decision" => row}
    end

    def read_rows(data, kind)
      rows = data.fetch(kind, [])
      unless rows.is_a?(Array)
        issue(kind, rows, "invalid", "expected a list of decisions")
        return
      end
      valid, malformed = rows.partition { |row| row.is_a?(Hash) }
      malformed.each { |row| issue(kind, row, "invalid", "expected a decision mapping") }
      valid.group_by { |row| yield(row) }.each do |key, group|
        @mapped_codes << key if kind == "orcid"
        group.each do |row|
          if group.size != 1
            issue(kind, row, "invalid", "duplicate decision key")
          elsif (error = schema_error(kind, row))
            issue(kind, row, "invalid", error)
          elsif kind == "fields"
            inspect_field(key, row)
          else
            inspect_orcid(row["put_code"], row)
          end
        end
      end
    end

    def schema_error(kind, row)
      required = kind == "fields" ? FIELD_KEYS : ORCID_KEYS
      optional = kind == "fields" ? %w[canonical_pmid] : []
      required = required + ["source_pmid"] if kind == "fields" && row["source"] == "PubMed"
      required += %w[source_put_code source_pmid] if kind == "fields" && row["source"] == "ORCID"
      return "missing or unknown keys" unless (required - row.keys).empty? && (row.keys - required - optional).empty?
      return "missing rationale or evidence" unless %w[rationale evidence].all? { |k| row[k].is_a?(String) && !row[k].strip.empty? }
      return "invalid review date" unless Date.iso8601(row["reviewed_on"].to_s).to_s == row["reviewed_on"].to_s
      if kind == "fields"
        return "unsupported source or field" unless {"Crossref" => %w[title authors venue year], "PubMed" => %w[title venue year], "ORCID" => %w[title year]}.fetch(row["source"], []).include?(row["field"])
        return "unknown disposition" unless row["disposition"] == "accept_canonical"
        return "invalid work identifier or DOI" unless text?(row["work_id"]) && valid_doi?(row["doi"])
        return "invalid source PMID" if row["source"] == "PubMed" && !/\A[1-9]\d*\z/.match?(row["source_pmid"].to_s)
        if row["source"] == "ORCID"
          return "invalid ORCID put code" unless row["source_put_code"].is_a?(Integer) && row["source_put_code"].positive?
          return "invalid ORCID PMID" unless row["source_pmid"].nil? || /\A[1-9]\d*\z/.match?(row["source_pmid"].to_s)
        end
        return "invalid canonical PMID" if row["canonical_pmid"] && !/\A[1-9]\d*\z/.match?(row["canonical_pmid"].to_s)
        return "invalid observed values" unless [row["canonical_value"], row["source_value"]].all? { |v| text?(v) || v.is_a?(Integer) || (row["field"] == "year" && v.is_a?(Hash) && !v.empty?) }
      else
        return "invalid put code" unless row["put_code"].is_a?(Integer) && row["put_code"].positive?
        return "invalid target kind" unless %w[work education].include?(row["target_kind"])
        return "invalid title, type or target ID" unless %w[title type target_id target_title target_type].all? { |k| text?(row[k]) }
        return "invalid year" unless %w[year target_year].all? { |k| row[k].is_a?(Integer) && (1000..9999).cover?(row[k]) }
        return "invalid DOI" unless %w[doi target_doi].all? { |k| row[k].nil? || valid_doi?(row[k]) }
        return "invalid PMID" unless %w[pmid target_pmid].all? { |k| row[k].nil? || /\A[1-9]\d*\z/.match?(row[k].to_s) }
      end
      nil
    rescue Date::Error
      "invalid review date"
    end

    def text?(value)
      value.is_a?(String) && !value.strip.empty?
    end

    def valid_doi?(value)
      text?(value) && value == MetadataReconciliation.normalize_doi(value) && %r{\A10\.\d{4,9}/\S+\z}.match?(value)
    end

    def inspect_field(key, row)
      source, id, field = key
      target = @targets.select { |t| t["id"] == id }
      doi = row["doi"]
      same_doi = @targets.select { |t| MetadataReconciliation.normalize_doi(t["doi"]) == doi }
      if target.size != 1 || same_doi != target || target.first[field] != row["canonical_value"] ||
          MetadataReconciliation.normalize_pmid(target.first["pmid"]) != row["canonical_pmid"].to_s
        return issue("fields", row, "stale", "canonical target, identifier or value changed")
      end
      records = @sources.fetch(source).select do |r|
        source == "ORCID" ? r["put_code"] == row["source_put_code"] : MetadataReconciliation.normalize_doi(r["doi"]) == doi
      end
      if records.empty?
        return issue("fields", row, "unused", "source record unavailable")
      end
      observed = source == "ORCID" ? records.first[field] : MetadataReconciliation.bibliographic_fields(source, records.first)[field]
      if records.size != 1 || observed != row["source_value"] ||
          MetadataReconciliation.normalize_doi(records.first["doi"]) != doi ||
          (%w[PubMed ORCID].include?(source) && MetadataReconciliation.normalize_pmid(records.first["pmid"]) != row["source_pmid"].to_s)
        return issue("fields", row, "stale", "source record duplicated or observed value changed")
      end
      @fields[key] = row
      @pending[row] = "fields"
    end

    def inspect_orcid(code, row)
      records = @sources.fetch("ORCID").select { |r| r["put_code"] == code }
      targets = @targets.select { |t| t["id"] == row["target_id"] }
      if targets.size != 1 || targets.first["target_kind"] != row["target_kind"]
        return issue("orcid", row, "stale", "canonical target missing, moved or duplicated")
      end
      target = targets.first
      unless FINGERPRINT.all? { |k| row["target_#{k}"] == target[k] }
        return issue("orcid", row, "stale", "canonical target fingerprint changed")
      end
      if records.empty?
        return issue("orcid", row, "unused", "ORCID put code unavailable")
      end
      unless records.size == 1 && FINGERPRINT.all? { |k| row[k] == records.first[k] }
        return issue("orcid", row, "stale", "ORCID put code duplicated or identity fields changed")
      end
      if row["doi"].nil? && row["pmid"].nil?
        titles = [row["target_title"], row["title"]].map { |s| MetadataReconciliation.normalize_text(s) }
        if @targets.any? { |t| t["id"] != target["id"] && titles.include?(MetadataReconciliation.normalize_text(t["title"])) }
          return issue("orcid", row, "stale", "another target has the same title; review identity and version")
        end
      end
      %w[doi pmid].each do |k|
        observed = row[k]
        expected = row["target_#{k}"]
        ambiguous = [expected, observed].compact.uniq.any? do |value|
          @targets.any? { |t| t["id"] != target["id"] && MetadataReconciliation.identifier(t, k) == value.to_s }
        end
        if ambiguous || (expected && observed && observed != expected)
          return issue("orcid", row, "stale", "conflicting #{k.upcase} identity evidence")
        end
      end
      @orcids[code] = row
      @pending[row] = "orcid"
    end
  end
end
