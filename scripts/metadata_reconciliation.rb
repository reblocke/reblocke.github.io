# frozen_string_literal: true

require "cgi"
require "json"
require_relative "metadata_adjudications"

module MetadataReconciliation
  module_function

  def stable_pretty_json(value)
    # Pretty JSON can spread empty containers over several lines. String values never
    # contain a literal newline, so tightening these containers preserves quoted text.
    JSON.pretty_generate(value).gsub(/\[\s*\n\s*\]/, "[]").gsub(/\{\s*\n\s*\}/, "{}")
  end

  def normalize_doi(value)
    value.to_s.strip.sub(%r{\Ahttps?://(?:dx\.)?doi\.org/}i, "").sub(/\Adoi:\s*/i, "").downcase
  end

  def normalize_pmid(value)
    value.to_s.strip.sub(/\Apmid:\s*/i, "")
  end

  def identifier(record, key)
    key == "doi" ? normalize_doi(record[key]) : normalize_pmid(record[key])
  end

  def normalize_text(value)
    CGI.unescapeHTML(value.to_s.gsub(%r{</?(?:i|b|em|strong|sub|sup|span|p|jats:[\w-]+)\b[^>]*>}i, ""))
      .unicode_normalize(:nfkc)
      .gsub(/[‘’]/, "'")
      .gsub(/[‐‑‒–—―−]/, "-")
      .downcase.strip.sub(/[.]\z/, "").split.join(" ")
  end

  def normalize_name(value)
    normalize_text(value).gsub(/[\p{P}\p{S}]+/, " ").split.join(" ")
  end

  def split_suffix(value, source: false)
    # In a Vancouver byline "Carr JR" denotes initials. "Carr JR Jr" has a suffix.
    pattern = source ? /[\s,]+(Jr\.?|Sr\.?|II|III|IV)\z/i : /[\s,]+(Jr\.?|Sr\.?|II|III|IV)\z/
    suffix = value[pattern, 1]
    [suffix ? value.delete_suffix(suffix).sub(/[\s,]+\z/, "") : value, normalize_name(suffix)]
  end

  def canonical_author(author)
    name, suffix = split_suffix(author)
    parts = name.match(/\A(.+?)\s+((?:[[:upper:]][.\-\s]*)+)\z/)
    family, family_suffix = split_suffix(parts ? parts[1] : name)
    [normalize_name(family), parts ? parts[2].gsub(/[^[:upper:]]/, "") : "", suffix.empty? ? family_suffix : suffix]
  end

  def source_author(author)
    family, given = author.split(/\s*,\s*/, 2)
    family, family_suffix = split_suffix(family.to_s, source: true)
    given, given_suffix = split_suffix(given.to_s, source: true)
    initials = if /\A[[:upper:]]{2,3}\z/.match?(given)
      given
    else
      given.split(/[.\p{Dash}\s]+/).map { |part| part[0]&.upcase }.join
    end
    [normalize_name(family), initials, family_suffix.empty? ? given_suffix : family_suffix]
  end

  def authors_equivalent?(canonical, source)
    truncated = canonical.to_s.match?(/(?:,?\s+)et\s+al\.?\z/i)
    authors = canonical.to_s.sub(/(?:,?\s+)et\s+al\.?\z/i, "").split(/\s*,\s*/)
    observed = source.to_s.split(/\s*;\s*/)
    return false if authors.empty? || authors.any?(&:empty?) || authors.size > observed.size
    return false unless truncated || authors.size == observed.size

    authors.zip(observed).all? do |curated, external|
      family, initials, suffix = canonical_author(curated)
      other_family, other_initials, other_suffix = source_author(external)
      family == other_family && !family.empty? && suffix == other_suffix &&
        (initials.start_with?(other_initials) || other_initials.start_with?(initials))
    end
  end

  def equivalent?(field, canonical, source)
    case field
    when "authors" then authors_equivalent?(canonical, source)
    when "year" then /\A\d{4}\z/.match?(canonical.to_s) && canonical.to_s == source.to_s
    when "venue"
      canonical.to_s.split(/\s+\/\s+/).any? { |part| normalize_text(part) == normalize_text(source) } ||
        normalize_text(canonical) == normalize_text(source)
    else
      normalize_text(canonical) == normalize_text(source)
    end
  end

  # NLM Catalog names and title abbreviations. Match complete forms on both sides.
  # Catalog IDs: 8109073, 100897395, 101231977 and 101767986.
  NLM_VENUES = [
    ["Medical Decision Making", "Med Decis Making", "Medical decision making : an international journal of the Society for Medical Decision Making"],
    ["Obesity Reviews", "Obes Rev", "Obesity reviews : an official journal of the International Association for the Study of Obesity"],
    ["Journal of Clinical Sleep Medicine", "J Clin Sleep Med", "Journal of clinical sleep medicine : JCSM : official publication of the American Academy of Sleep Medicine"],
    ["medRxiv", "medRxiv : the preprint server for health sciences"]
  ].map { |variants| variants.map { |name| normalize_text(name) }.freeze }.freeze

  def bibliographic_fields(source, record)
    return record.slice("title", "authors", "venue", "year") if source == "Crossref"

    values = record.slice("title", "venue")
    dates = record.slice("pubdate", "epubdate").reject { |_, value| value.to_s.strip.empty? }
    values["year"] = dates unless pubmed_years(dates).empty?
    values
  end

  def pubmed_years(dates)
    dates.values.flat_map { |v| v.to_s.scan(/\b[12]\d{3}\b/) }.uniq
  end

  def matches_field?(source, field, canonical, observed, record)
    if source == "PubMed" && field == "year"
      return pubmed_years(observed).include?(canonical.to_s)
    end
    return true if equivalent?(field, canonical, observed)

    return false unless source == "PubMed" && field == "venue"
    abbreviation = record["venue_abbreviation"]
    return true if !abbreviation.to_s.strip.empty? && normalize_text(canonical) == normalize_text(abbreviation)
    NLM_VENUES.any? do |forms|
      forms.include?(normalize_text(canonical)) && forms.include?(normalize_text(observed))
    end
  end

  def education_targets(cv)
    Array(cv["education"]).filter_map do |education|
      # The CV contains one bibliographic work as a thesis note attached to a degree.
      title = education["note"].to_s[/\AHonors thesis:\s*(.+)\z/i, 1]
      next unless title

      {"id" => education["id"], "target_kind" => "education", "title" => title,
       "type" => "education", "year" => education["dates"].to_s[/\d{4}\z/]&.to_i}
    end
  end

  def resolve_identity(record, targets)
    ids = %w[doi pmid].to_h { |k| [k, identifier(record, k)] }.reject { |_, value| value.empty? }
    matches = targets.select { |t| ids.any? { |k, v| identifier(t, k) == v } }
    reason = if (ids["doi"] && !%r{\A10\.\d{4,9}/\S+\z}.match?(ids["doi"])) ||
        (ids["pmid"] && !/\A[1-9]\d*\z/.match?(ids["pmid"]))
      "invalid identifier"
    elsif matches.size > 1
      "identifiers resolve to multiple canonical records"
    elsif matches.one?
      target = matches.first
      if targets.count { |t| t["id"] == target["id"] } != 1
        "duplicate canonical target ID"
      elsif ids.any? { |k, v| !identifier(target, k).empty? && identifier(target, k) != v }
        "source and canonical identifiers disagree"
      end
    end
    evidence = matches.map { |t| t.slice("id", "doi", "pmid") }.sort_by { |t| t.values.map(&:to_s) }
    [reason ? nil : matches.first, reason, evidence]
  end

  def compare_record(report, rules, source, record, target)
    base = {"id" => target["id"], "doi" => normalize_doi(target["doi"]), "source" => source}
    base["pmid"] = record["pmid"] if source == "PubMed"
    groups = Hash.new { |h, k| h[k] = [] }
    bibliographic_fields(source, record).each do |field, observed|
      next if observed.nil? || observed.to_s.strip.empty?

      curated = target[field]
      details = {"field" => field, "source" => observed}
      if curated.nil? || curated.to_s.strip.empty?
        groups["missing_canonical_fields"] << details
      elsif !matches_field?(source, field, curated, observed, record)
        details["canonical"] = curated
        if (rule = rules.field(source, target, field))
          details["adjudication"] = rules.use(rule)
          groups["acknowledged_differences"] << details
        else
          groups["source_conflicts"] << details
        end
      end
    end
    groups.each { |key, fields| report[key] << base.merge("fields" => fields) }
  end

  def orcid_candidate(report, record, targets)
    report["orcid_candidates"] << record
    title = normalize_text(record["title"])
    return if title.empty?

    possible = targets.select { |t| normalize_text(t["title"]) == title }
    return if possible.empty?

    matches = possible.map do |target|
      target.slice("id", "target_kind", "title", "year", "type", "doi", "pmid").merge(
        "same_year" => !record["year"].nil? && record["year"] == target["year"]
      )
    end
    report["possible_matches"] << {"record" => record, "targets" => matches.sort_by { |t| t["id"].to_s }, "basis" => "normalized title"}
  end

  def orcid_metadata_differences(record, target)
    %w[title year].filter_map do |field|
      canonical = target[field]
      observed = record[field]
      next if [canonical, observed].any? { |v| v.to_s.strip.empty? }
      next if field == "year" && [canonical, observed].any? { |v| !/\A\d{4}\z/.match?(v.to_s) }
      next if equivalent?(field, canonical, observed)

      {"field" => field, "canonical" => canonical, "source" => observed}
    end
  end

  def competing_pubmed_ids(records)
    records.group_by { |r| normalize_doi(r["doi"]) }.reject { |doi, _| doi.empty? }
      .transform_values { |rows| rows.map { |r| normalize_pmid(r["pmid"]) }.reject(&:empty?).uniq.sort }
      .select { |_, ids| ids.size > 1 }
  end

  def build(work:, orcid_records:, crossref_records:, pubmed_records: [], cv: {}, adjudications: {})
    items = Array(work["items"]).map { |w| w.merge("target_kind" => "work") }
    repos = Array(work["repositories"]).map { |w| w.merge("target_kind" => "repository") }
    targets = items + repos + education_targets(cv)
    sources = {"ORCID" => Array(orcid_records), "Crossref" => Array(crossref_records), "PubMed" => Array(pubmed_records)}
    competing = competing_pubmed_ids(sources.fetch("PubMed"))
    rules = Adjudications.new(adjudications, targets, sources)
    keys = %w[orcid_candidates possible_matches orcid_matches orcid_metadata_differences missing_canonical_fields source_conflicts acknowledged_differences identifier_conflicts unmatched_source_records]
    report = keys.to_h { |key| [key, []] }
    sources.each do |source, records|
      key = {"ORCID" => "put_code", "Crossref" => "doi", "PubMed" => "pmid"}.fetch(source)
      grouped = records.group_by { |r| key == "put_code" ? r[key].to_s : identifier(r, key) }
      records.sort_by { |r| [r["put_code"].to_i, normalize_doi(r["doi"]), normalize_pmid(r["pmid"]), JSON.generate(r.sort.to_h)] }.each do |record|
        primary_id = key == "put_code" ? record[key].to_s : identifier(record, key)
        target, reason, evidence = resolve_identity(record, targets)
        reason = "duplicate source record" if !primary_id.empty? && grouped.fetch(primary_id).size > 1
        if source == "PubMed" && (pmids = competing[normalize_doi(record["doi"])])
          reason = "distinct PubMed identifiers share a DOI"
        end
        if source == "ORCID" && !(record["put_code"].is_a?(Integer) && record["put_code"].positive?)
          reason = "missing or invalid ORCID put code"
        end
        if source == "ORCID" && target && [target["type"], record["type"]].sort_by(&:to_s) == %w[journal-article preprint]
          reason = "preprint and journal article have conflicting version evidence"
        end
        if source == "ORCID" && target
          differences = orcid_metadata_differences(record, target)
          if differences.size == 2 && !rules.orcids.key?(record["put_code"])
            reason ||= "both title and year disagree with the identifier match"
            evidence = [target.slice("id", "doi", "pmid", "title", "year", "type")]
          elsif !differences.empty?
            base = {"source" => source, "record" => record, "target_id" => target["id"]}
            accepted, unresolved = differences.partition do |difference|
              rule = rules.field(source, target, difference["field"], record["put_code"])
              if rule && !reason && (!rules.mapped_code?(record["put_code"]) || rules.orcids.key?(record["put_code"]))
                difference["adjudication"] = rules.use(rule)
              end
            end
            unless accepted.empty?
              report["acknowledged_differences"] << base.merge("id" => target["id"], "doi" => normalize_doi(target["doi"]), "fields" => accepted)
            end
            report["orcid_metadata_differences"] << base.merge("fields" => unresolved) unless unresolved.empty?
          end
        end
        if reason
          conflict = {"source" => source, "record" => record, "targets" => evidence, "reason" => reason}
          conflict["competing_pmids"] = pmids if source == "PubMed" && pmids
          report["identifier_conflicts"] << conflict
        end
        if source == "ORCID"
          code = record["put_code"]
          rule = rules.orcids[code]
          if rule && !reason
            report["orcid_matches"] << {"put_code" => code, "record" => record, "target_id" => rule["target_id"], "adjudication" => rules.use(rule)}
          elsif reason || rules.mapped_code?(code) || !target
            orcid_candidate(report, record, targets)
          end
        elsif !reason && target
          compare_record(report, rules, source, record, target) if target["target_kind"] == "work"
        elsif !reason
          report["unmatched_source_records"] << {"source" => source, "record" => record}
        end
      end
    end
    report["adjudication_issues"] = rules.finish
    report
  end
end
