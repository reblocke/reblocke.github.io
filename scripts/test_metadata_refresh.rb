#!/usr/bin/env ruby
# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "refresh_external_metadata"

class MetadataRefreshTest < Minitest::Test
  ORCID = "0000-0002-3588-5238"
  PERSON = {"given_name" => "Brian", "family_name" => "Locke", "schema" => {"orcid_id" => ORCID}}.freeze
  WORK = {"items" => [{"id" => "published", "doi" => "10.1234/article", "pmid" => "1"}], "repositories" => []}.freeze
  DAY = Date.new(2026, 12, 3)
  class Stub
    def initialize(&handler)
      @handler = handler
    end
    def get(url, params = {}, headers = {}, xml: false) = @handler.call(url, params, headers, xml)
    def github_headers = {}
    def orcid_headers = {}
  end

  class HTTPStub < MetadataRefresh::Client
    attr_reader :delays
    def initialize(responses)
      @responses = responses
      @delays = []
      super({"NCBI_API_KEY" => "synthetic-secret"}, pause: ->(n) { @delays << n })
    end
    def transmit(_uri, _request)
      status, delay, body, headers = @responses.shift || raise("unexpected HTTP request")
      result = Net::HTTPResponse::CODE_TO_OBJ.fetch(status).new("1.1", status, "")
      result["Retry-After"] = delay if delay
      headers&.each { |key, value| result[key] = value }
      result.instance_variable_set(:@read, true)
      result.body = body
      result
    end
  end

  def test_rate_limit_retry_and_redacted_authorization_failure
    client = HTTPStub.new([["429", "2", ""], ["200", nil, '{"ok":true}']])
    assert_equal({"ok" => true}, client.get("#{MetadataRefresh::EUTILS}/esearch.fcgi"))
    assert_includes client.delays, 2
    error = assert_raises(MetadataRefresh::SourceError) do
      HTTPStub.new([["401", nil, "synthetic-secret"]]).get("#{MetadataRefresh::EUTILS}/esearch.fcgi")
    end
    assert_equal "HTTP 401", error.message
    assert_raises(MetadataRefresh::SourceError) { HTTPStub.new([["429","600",""]]).get("https://example.org") }
    exhausted = HTTPStub.new([["403", nil, "", {"X-RateLimit-Remaining" => "0", "X-RateLimit-Reset" => (Time.now.to_i + 600).to_s}],
                              ["200", nil, "{}"]])
    assert_raises(MetadataRefresh::SourceError) { exhausted.get("https://api.github.com/repos/example/a") }
    assert_raises(MetadataRefresh::SourceError) { exhausted.get("https://api.github.com/repos/example/b") }
    assert_empty exhausted.delays
    assert_equal({}, exhausted.get("https://api.crossref.org/works"))
  end

  def test_partial_harvest_preserves_cached_rows_and_marks_downstream_coverage
    Dir.mktmpdir do |dir|
      data = File.join(dir, "_data")
      ext = File.join(data, "external")
      FileUtils.mkdir_p(ext)
      File.write(File.join(data, "person.yml"), PERSON.to_yaml)
      File.write(File.join(data, "work.yml"), WORK.to_yaml)
      cache = {"github_repositories" => [{"full_name" => "reblocke/example"}],
               "orcid_works" => [{"put_code" => 1, "doi" => "10.1234/old", "pmid" => "2"}],
               "crossref_works" => [{"doi" => "10.1234/old", "title" => "Retain this record"}],
               "pubmed_works" => [{"pmid" => "2", "title" => "Retain this PMID"}]}
      cache.each { |key, rows| MetadataRefresh.write(ext, key, rows) }
      stub = Stub.new do |url, *_|
        case url
        when /api.github/ then raise MetadataRefresh::SourceError.new("HTTP 403", 403)
        when /pub.orcid/ then {"incomplete" => true}
        when /crossref.*article/ then {"message" => {"DOI" => "10.1234/article", "title" => ["New"], "type" => "journal-article"}}
        when /crossref.*old/ then raise MetadataRefresh::SourceError.new("HTTP 429", 429)
        when /esummary/ then {"result" => {"uids" => ["1"], "1" => {"uid" => "1", "title" => "New", "articleids" => []}}}
        else raise "unexpected request"
        end
      end
      capture_io { MetadataRefresh.run(root: dir, client: stub) }
      summary = MetadataRefresh.read(ext, "refresh_summary", {})["sources"]
      assert_equal %w[partial stale stale partial], %w[crossref github orcid pubmed].map { |s| summary[s]["state"] }
      %w[github_repositories orcid_works crossref_works pubmed_works].each do |s|
        assert_includes MetadataRefresh.read(ext, s, []), cache[s][0]
      end
      assert_equal 2, summary["pubmed"]["record_count"]
      assert_equal ["2","orcid"], summary["pubmed"]["issues"].map { |i| i["id"] }
      refute File.exist?(MetadataRefresh.path(ext, "discovery"))
    end
  end

  def test_crossref_missing_fields_identity_and_registration_coverage
    works = {"items" => %w[other wrong missing].map { |id| {"doi" => "10.9999/#{id}"} }, "repositories" => []}
    stub = Stub.new do |url, *_|
      case url
      when /doi.org\/ra/ then [{"DOI" => "10.9999/other", "RA" => "DataCite"}]
      when /other/ then raise MetadataRefresh::SourceError.new("HTTP 404", 404)
      when /wrong/ then {"message" => {"DOI" => "10.1234/different"}}
      when /missing/ then {"message" => {"DOI" => "10.9999/missing", "title" => ["Changed title"], "type" => "journal-article"}}
      end
    end
    old = {"doi" => "10.9999/missing", "authors" => "Alpha, B"}
    snapshot = MetadataRefresh::Snapshot.new([old], "doi")
    MetadataRefresh::Harvest.new(stub, PERSON, works).crossref(snapshot, [])
    assert_equal [old], snapshot.rows
    assert_equal "DataCite", snapshot.status["outside_coverage"][0]["registration_agency"]
    assert_equal %w[10.9999/missing 10.9999/wrong], snapshot.status["issues"].map { |i| i["id"] }
    assert_equal "Changed title", snapshot.status["issues"].first.dig("observed_record","title")
    assert_equal "10.1234/different", snapshot.status["issues"].last["observed_identifier"]
  end

  def test_disappearing_identity_fields_and_duplicate_rows_preserve_last_good
    previous = {"pmid" => "1", "doi" => "10.1234/conflicting", "title" => "Previous"}
    snapshot = MetadataRefresh::Snapshot.new([previous], "pmid")
    stub = Stub.new { |*_| {"result" => {"uids" => ["1"], "1" => {"uid" => "1", "title" => "Incomplete", "articleids" => []}}} }
    MetadataRefresh::Harvest.new(stub, PERSON, WORK).pubmed(snapshot, [])
    assert_equal [previous], snapshot.rows
    assert_equal "stale", snapshot.status["state"]
    assert_nil snapshot.issues.first.fetch("observed_record")["doi"]
    snapshot = MetadataRefresh::Snapshot.new([previous], "pmid")
    snapshot.add(previous.merge("title" => "first"))
    assert_raises(MetadataRefresh::SourceError) { snapshot.add(previous.merge("title" => "second")) }
    assert_equal [previous], snapshot.rows
  end

  def test_incomplete_listing_and_individually_confirmed_removal
    old = %w[still-listed missing removed].map { |id| {"full_name" => id} }
    stub = Stub.new do |url, *_|
      raise MetadataRefresh::SourceError.new("HTTP 404", 404) if url.end_with?("removed")
      {"private" => false}
    end
    harvest = MetadataRefresh::Harvest.new(stub, PERSON, WORK)
    snapshot = MetadataRefresh::Snapshot.new(old, "full_name")
    assert_raises(MetadataRefresh::SourceError) { harvest.confirm_absences(snapshot, {}) { |id| id } }
    snapshot.add(old.first)
    harvest.confirm_absences(snapshot, {}) { |id| id }
    assert_equal %w[missing still-listed], snapshot.rows.map { |r| r["full_name"] }
    assert_equal ["removed"], snapshot.changes["removed"]
    assert_equal "partial", snapshot.status["state"]
  end

  def test_pubmed_conflicting_dois_survive_both_harvest_paths
    ids = [{"idtype" => "doi", "value" => "10.1234/other"}, {"idtype" => "doi", "value" => "10.1234/article"}]
    stub = Stub.new do |url, *_|
      case url
      when /esummary/ then {"result" => {"uids" => ["1"], "1" => {"uid" => "1", "title" => "Changed", "articleids" => ids}}}
      when /esearch/ then {"esearchresult" => {"count" => "1", "idlist" => ["1"]}}
      when /efetch/
        "<PubmedArticleSet>#{article("1").sub("</ArticleIdList>", "<ArticleId IdType='doi'>10.1234/other</ArticleId></ArticleIdList>")}</PubmedArticleSet>"
      when /crossref/ then {"message" => {"total-results" => 0, "items" => []}}
      end
    end
    old = {"pmid" => "1", "title" => "Previous"}
    snapshot = MetadataRefresh::Snapshot.new([old], "pmid")
    MetadataRefresh::Harvest.new(stub, PERSON, WORK).pubmed(snapshot, [])
    assert_equal [old], snapshot.rows
    assert_equal %w[10.1234/article 10.1234/other], snapshot.issues.first.fetch("observed_identifiers")
    result = MetadataRefresh::Discovery.new(stub, PERSON, WORK, DAY).run({})
    row = result.fetch("records").first
    assert_equal "conflicting identifiers", row["review_status"]
    assert_nil row["doi"]
    assert_equal %w[10.1234/article 10.1234/other], row["observed_dois"]
  end

  def article(id, first: "Brian", affiliation: "University of Utah", doi: "10.1234/article")
    "<PubmedArticle><MedlineCitation><PMID>#{id}</PMID><Article><ArticleTitle>A study</ArticleTitle>" \
      "<Journal><JournalIssue><PubDate><Year>2024</Year></PubDate></JournalIssue></Journal>" \
      "<AuthorList><Author><LastName>Locke</LastName><ForeName>#{first}</ForeName><AffiliationInfo><Affiliation>#{affiliation}</Affiliation></AffiliationInfo></Author></AuthorList>" \
      "<PublicationTypeList><PublicationType>Journal Article</PublicationType></PublicationTypeList></Article></MedlineCitation>" \
      "<PubmedData><ArticleIdList><ArticleId IdType='doi'>#{doi}</ArticleId></ArticleIdList>" \
      "<History><PubMedPubDate PubStatus='entrez'><Year>2026</Year></PubMedPubDate></History></PubmedData></PubmedArticle>"
  end

  def crossref_row(doi)
    {"DOI" => doi, "title" => ["A study"], "author" => [{"family" => "Locke", "given" => "Brian", "ORCID" => "https://orcid.org/#{ORCID}"}],
     "type" => "posted-content", "subtype" => "preprint", "posted" => {"date-parts" => [[2024,1,2]]},
     "indexed" => {"date-time" => "2026-12-01T01:02:03Z"}}
  end

  def harvest_group(group, old, detail = {})
    client = Stub.new { |url, *_| url.end_with?("/works") ? {"group" => [group]} : detail }
    snapshot = MetadataRefresh::Snapshot.new([old], "put_code")
    MetadataRefresh::Harvest.new(client, PERSON, WORK).orcid(snapshot)
    snapshot
  end

  def orcid_summary(code)
    {"put-code" => code, "title" => {"title" => {"value" => "A study"}}, "type" => "journal-article"}
  end

  def test_missing_orcid_identifiers_preserve_cached_work
    old = {"put_code" => 10, "doi" => "10.1234/cached", "pmid" => "81"}
    group = {"work-summary" => [orcid_summary(10)]}
    snapshot = harvest_group(group, old)
    assert_equal [old], snapshot.rows
    refute_equal "complete", snapshot.status["state"]
    empty = {"external-id" => []}
    group["external-ids"] = empty
    assert_equal [old], harvest_group(group, old).rows
    confirmed = harvest_group(group, old, {"put-code" => 10, "external-ids" => empty})
    assert_equal "complete", confirmed.status["state"]
    assert_nil confirmed.rows.first["doi"]
  end

  def test_orcid_group_order_preserves_existing_representative
    group = {"work-summary" => [orcid_summary(10), orcid_summary(20)], "external-ids" => {"external-id" => []}}
    old = {"put_code" => 20}
    forward = harvest_group(group, old)
    reverse = harvest_group(group.merge("work-summary" => group["work-summary"].reverse), old)
    assert_equal [20], forward.rows.map { |row| row["put_code"] }
    assert_equal reverse.rows, forward.rows
    assert_equal "complete", forward.status["state"]
  end

  def test_two_pmids_sharing_a_doi_require_review
    work = {"repositories" => [], "items" => [WORK["items"].first.reject { |k| k == "pmid" }]}
    rows = %w[81 82].map { |id| {"pmid" => id, "doi" => "10.1234/article"} }
    report = MetadataReconciliation.build(work: work, orcid_records: [], crossref_records: [], pubmed_records: rows)
    assert_equal %w[81 82], report.fetch("identifier_conflicts").map { |r| r.fetch("record").fetch("pmid") }
    previous = {"records" => rows.map { |r| r.merge("source" => "pubmed", "source_id" => r["pmid"]) }}
    client = Stub.new { |url, *_| url.include?("esearch") ? {"esearchresult" => {"count" => "0", "idlist" => []}} : {"message" => {"total-results" => 0, "items" => []}} }
    records = MetadataRefresh::Discovery.new(client, PERSON, work, DAY).run(previous)["records"]
    assert_equal ["conflicting identifiers"], records.map { |r| r["review_status"] }.uniq
    assert records.all? { |r| r["competing_pmids"] == %w[81 82] }
  end

  def test_verified_github_repository_rename
    renamed = {"id" => 45, "full_name" => "reblocke/new", "private" => false, "owner" => {"login" => "reblocke"}, "html_url" => "https://github.com/reblocke/new"}
    %w[verified different unavailable].each do |scenario|
      client = HTTPStub.new([["200", nil, [renamed].to_json], ["404", nil, "{}"],
        ["301", nil, "", {"Location" => "https://api.github.com/repositories/45"}],
        [scenario == "unavailable" ? "404" : "200", nil, renamed.merge("id" => scenario == "different" ? 46 : 45).to_json]])
      snapshot = MetadataRefresh::Snapshot.new([{"full_name" => "reblocke/old"}], "full_name")
      MetadataRefresh::Harvest.new(client, PERSON, WORK).github(snapshot)
      if scenario == "verified"
        assert_equal ["reblocke/new"], snapshot.rows.map { |row| row["full_name"] }
        assert_equal "complete", snapshot.status["state"]
      else
        assert_equal ["reblocke/new", "reblocke/old"], snapshot.rows.map { |row| row["full_name"] }
        assert_equal "partial", snapshot.status["state"]
      end
    end
  end

  def test_crossref_count_drift_keeps_checkpoint
    [1, 3].each do |changed_total|
      client = Stub.new do |url, params, *_|
        if url.include?("esearch")
          {"esearchresult" => {"count" => "0", "idlist" => []}}
        else
          first = params["cursor"] == "*"
          {"message" => {"total-results" => first ? 2 : changed_total, "next-cursor" => "next",
                         "items" => first ? [crossref_row("10.1234/a")] : []}}
        end
      end
      previous = {"windows" => {"crossref" => {"last_complete_through" => "2026-11-28"}}}
      report = MetadataRefresh::Discovery.new(client, PERSON, WORK, DAY).run(previous)
      assert_equal "2026-11-28", report.dig("windows", "crossref", "last_complete_through")
      assert_match(/count changed/, report.dig("sources", "crossref", "issues").first["reason"])
    end
  end

  def test_retry_uses_the_incomplete_window_even_on_a_later_day
    filters = []
    client = Stub.new do |url, params, *_|
      if url.include?("esearch")
        {"esearchresult" => {"count" => "0", "idlist" => []}}
      else
        filters << params.fetch("filter")
        first = params["cursor"] == "*"
        {"message" => {"total-results" => first ? 2 : 1, "next-cursor" => "next",
                       "items" => first ? [crossref_row("10.1234/a")] : []}}
      end
    end
    incomplete = MetadataRefresh::Discovery.new(client, PERSON, WORK, DAY).run({})
    MetadataRefresh::Discovery.new(client, PERSON, WORK, DAY + 1).run(incomplete)
    assert_nil incomplete.dig("windows", "crossref", "last_complete_through")
    assert_equal filters.first(2), filters.last(2)
  end

  def test_searches_are_bounded_incremental_review_only_and_preserve_versions
    offsets = []
    cursors = []
    stub = Stub.new do |url, p, _headers, xml|
      case url
      when /esearch/
        assert_includes p.fetch("term"), ORCID
        assert_includes p.fetch("term"), "Intermountain[ad]"
        assert_equal "edat", p.fetch("datetype")
        assert_equal "2026/11/24", p.fetch("mindate")
        offset = p.fetch("retstart")
        offsets << offset
        ids = offset.zero? ? (1..50).map(&:to_s) : ["51"]
        {"esearchresult" => {"count" => "51", "idlist" => ids}}
      when /efetch/
        assert xml
        records = p.fetch("id").split(",").map do |id|
          id == "1" ? article(id) : article(id, first: "Benjamin", affiliation: "Unknown", doi: "10.1234/other#{id}")
        end
        "<PubmedArticleSet>#{records.join}</PubmedArticleSet>"
      when /crossref/
        assert_includes p.fetch("filter"), "orcid:#{ORCID}"
        assert_includes p.fetch("filter"), "from-index-date:2026-09-05"
        cursors << p["cursor"]
        ids = p["cursor"] == "*" ? ["10.1234/article"] : ["10.1234/preprint"]
        {"message" => {"total-results" => 2, "items" => ids.map { |id| crossref_row(id) }, "next-cursor" => "next"}}
      end
    end
    previous = {"windows" => {"pubmed" => {"last_complete_through" => "2026-11-30"}}}
    result = MetadataRefresh::Discovery.new(stub, PERSON, WORK, DAY).run(previous)
    assert_equal [0,50], offsets
    assert_equal %w[* next], cursors
    assert_equal 53, result["records"].size
    assert_equal ["2026-12-03"], result["windows"].values.map { |w| w["last_complete_through"] }.uniq
    pmid1 = result["records"].find { |r| r["pmid"] == "1" }
    assert_equal ["crossref:10.1234/article"], pmid1["related_source_ids"]
    assert_equal "represented identifier", pmid1["review_status"]
    assert_equal "2024", pmid1["publication_date"]
    assert_equal "2026", pmid1["index_date"]
    ambiguous = result["records"].find { |r| r["pmid"] == "51" }
    assert_match(/ambiguous/, ambiguous["match_rationale"])
    preprint = result["records"].find { |r| r["doi"] == "10.1234/preprint" }
    assert_equal ["posted-content","preprint"], preprint["types"]
    assert_equal "candidate", preprint["review_status"]
    assert_empty preprint["related_source_ids"]
    assert_equal 1, WORK["items"].size
  end

  def test_discovery_failure_retains_last_good_and_stale_window
    previous = {"windows" => {"crossref" => {"last_complete_through" => "2026-12-01"}},
      "records" => [{"source" => "crossref", "source_id" => "10.1234/old", "doi" => "10.1234/old", "title" => "Older candidate"}]}
    stub = Stub.new do |url, *_|
      if url.include?("crossref")
        raise MetadataRefresh::SourceError.new("HTTP 401", 401)
      else
        {"esearchresult" => {"count" => "3", "idlist" => []}}
      end
    end
    result = MetadataRefresh::Discovery.new(stub, PERSON, WORK, DAY).run(previous)
    assert_equal "stale", result.dig("sources", "crossref","state")
    assert_equal "failed", result.dig("sources", "pubmed","state")
    assert_equal "Older candidate", result["records"][0]["title"]
    assert_equal "2026-12-01", result.dig("windows","crossref","last_complete_through")
    assert_nil result.dig("windows","pubmed","last_complete_through")
    repeated = MetadataRefresh::Discovery.new(stub, PERSON, WORK, DAY).run(result)
    assert_equal JSON.generate(result), JSON.generate(repeated)
  end

  def test_bound_does_not_advance_checkpoint_or_erase_previous_results
    calls = 0
    stub = Stub.new do |url, *_|
      if url.include?("crossref")
        rows = (1..50).map { |i| crossref_row("10.1234/#{calls * 50 + i}") }
        calls += 1
        {"message" => {"total-results" => 201, "items" => rows, "next-cursor" => "unchanged"}}
      else
        {"esearchresult" => {"count" => "0","idlist" => []}}
      end
    end
    previous = {"records" => [{"source" => "crossref", "source_id" => "10.1234/older", "doi" => "10.1234/older"}]}
    result = MetadataRefresh::Discovery.new(stub, PERSON, WORK, DAY).run(previous)
    assert_equal 4, calls
    assert_equal "partial", result.dig("sources","crossref","state")
    assert_equal 201, result.dig("sources","crossref","record_count")
    assert_nil result.dig("windows","crossref","last_complete_through")
  end
end
