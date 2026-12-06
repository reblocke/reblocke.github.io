# frozen_string_literal: true

require "nokogiri"

module MetadataRefresh
  # Independent searches produce an accumulating review inbox, never canonical records.
  class Discovery
    PAGE = 50
    LIMIT = 200
    DAYS = 90

    def initialize(client, person, work, today)
      @client, @today = client, today
      @orcid = person.fetch("schema").fetch("orcid_id")
      @family, @given = person.values_at("family_name", "given_name")
      @works = work.fetch("items") + work.fetch("repositories")
    end

    def run(previous)
      output = {"sources" => {}, "windows" => {}, "records" => []}
      old = previous.fetch("records", []).group_by { |r| r.fetch("source") }
      %w[pubmed crossref].each do |source|
        last = previous.dig("windows", source, "last_complete_through")
        from = [@today - (DAYS - 1), last ? Date.iso8601(last) - 6 : @today - (DAYS - 1)].max
        through = @today
        prior = previous.dig("windows", source)
        if prior && prior["from"] && prior["through"] && %w[partial stale failed].include?(previous.dig("sources", source, "state"))
          from, through = prior.values_at("from", "through").map { |date| Date.iso8601(date) }
        end
        window = {"from" => from.iso8601, "through" => through.iso8601, "last_complete_through" => last,
                  "date_basis" => source == "pubmed" ? "Entrez entry date" : "Crossref index date"}
        if last && Date.iso8601(last) < from - 1
          window["unsearched_interval"] = [(Date.iso8601(last) + 1).iso8601, (from - 1).iso8601]
        end
        cached = Array(old[source]).to_h { |r| [r.fetch("source_id"), r] }
        hits = {}
        issues = []
        begin
          public_send(source, from, through) do |row|
            id = row.fetch("source_id")
            if hits.key?(id)
              issues << {"id" => id, "reason" => "duplicate search identifier", "retained" => cached.key?(id),
                         "observed_records" => [hits.delete(id), row]}
              raise SourceError, "duplicate identifier in paginated search"
            end
            hits[id] = row
          end
          window["last_complete_through"] = through.iso8601
        rescue SourceError, KeyError, TypeError, Nokogiri::XML::SyntaxError => e
          issues << {"id" => "search", "reason" => MetadataRefresh.reason(e), "retained" => !cached.empty?}
        end
        records = cached.merge(hits)
        state = if issues.empty? then "complete"
                elsif !hits.empty? then "partial"
                elsif !cached.empty? then "stale"
                else "failed"
                end
        output["sources"][source] = {"state" => state, "record_count" => records.size,
                                    "window_hits" => hits.size, "issues" => issues}
        output["windows"][source] = window
        output["records"].concat(records.values)
      end
      output["records"].sort_by! { |r| [r["source"], r["source_id"]] }
      annotate(output["records"])
      output
    end

    def pubmed(from, through)
      # Both abbreviated bylines occur in this author's public citations.
      term = %("#{@orcid}"[auid] OR (("Locke B"[au] OR "Locke BW"[au]) AND ("University of Utah"[ad] OR Intermountain[ad])))
      base = {"db" => "pubmed", "retmode" => "json", "term" => term, "datetype" => "edat",
              "mindate" => from.strftime("%Y/%m/%d"), "maxdate" => through.strftime("%Y/%m/%d"), "retmax" => PAGE}
      offset = 0
      total = nil
      loop do
        result = MetadataRefresh.object(@client.get("#{EUTILS}/esearch.fcgi", base.merge("retstart" => offset)).fetch("esearchresult"))
        if result["ERROR"] || (result["errorlist"].is_a?(Hash) && result["errorlist"].values.any? { |v| !Array(v).empty? })
          raise SourceError, "PubMed reported an invalid search"
        end
        count = result.fetch("count").to_s
        raise SourceError, "invalid PubMed search count" unless count.match?(/\A\d+\z/)
        total ||= count.to_i
        raise SourceError, "PubMed result count changed during pagination" unless count.to_i == total
        ids = MetadataRefresh.array(result.fetch("idlist"))
        raise SourceError, "incomplete PubMed search page" unless ids.size == [PAGE, total - offset].min
        break if ids.empty?
        raise SourceError, "invalid PubMed search identifiers" unless ids.all? { |id| id.to_s.match?(/\A[1-9]\d*\z/) } && ids.uniq == ids
        xml = @client.get("#{EUTILS}/efetch.fcgi", {"db" => "pubmed", "retmode" => "xml", "id" => ids.join(",")}, {}, xml: true)
        articles = Nokogiri::XML(xml) { |config| config.strict.nonet }.xpath("/PubmedArticleSet/PubmedArticle")
        found = []
        articles.each do |article|
          citation = article.at_xpath("MedlineCitation")
          id = citation&.at_xpath("PMID")&.text
          raise SourceError, "unexpected PMID in article response" unless ids.include?(id)
          found << id
          authors = citation.xpath("Article/AuthorList/Author").map do |a|
            {"family" => a.at_xpath("LastName")&.text, "given" => a.at_xpath("ForeName")&.text || a.at_xpath("Initials")&.text,
             "orcid" => a.at_xpath("Identifier[@Source='ORCID']")&.text,
             "affiliations" => a.xpath("AffiliationInfo/Affiliation").map(&:text)}
          end
          types = citation.xpath("Article/PublicationTypeList/PublicationType").map(&:text)
          pubdate = citation.at_xpath("Article/Journal/JournalIssue/PubDate")
          dois = article.xpath("PubmedData/ArticleIdList/ArticleId[@IdType='doi']").map { |n| MetadataReconciliation.normalize_doi(n.text) }.reject(&:empty?).uniq.sort
          row = {"source" => "pubmed", "source_id" => id, "pmid" => id,
            "doi" => dois.size == 1 ? dois.first : nil,
            "title" => MetadataRefresh.required(citation.at_xpath("Article/ArticleTitle")&.text),
            "types" => types, "publication_date" => date_parts(pubdate),
            "index_date" => date_parts(article.at_xpath("PubmedData/History/PubMedPubDate[@PubStatus='entrez']"))}
          row["observed_dois"] = dois if dois.size > 1
          yield row.merge(author_evidence(authors))
        end
        raise SourceError, "PubMed returned incomplete article details" unless found.sort == ids.sort
        offset += ids.size
        break if offset >= total
        raise SourceError, "search exceeded #{LIMIT}-record pilot limit" if offset >= LIMIT
      end
    end

    def crossref(from, through)
      filter = "orcid:#{@orcid},from-index-date:#{from.iso8601},until-index-date:#{through.iso8601}"
      expected_total = nil
      cursor = "*"
      count = 0
      loop do
        params = {"filter" => filter, "rows" => PAGE, "cursor" => cursor, "mailto" => CONTACT}
        data = MetadataRefresh.object(@client.get("https://api.crossref.org/works", params).fetch("message"))
        total = data.fetch("total-results")
        raise SourceError, "invalid Crossref search count" unless total.is_a?(Integer) && total >= 0
        expected_total ||= total
        raise SourceError, "Crossref result count changed during pagination" unless total == expected_total
        items = MetadataRefresh.array(data.fetch("items"))
        raise SourceError, "inconsistent Crossref page size" if items.size > PAGE || count + items.size > total
        items.each do |w|
          MetadataRefresh.object(w)
          id = MetadataReconciliation.normalize_doi(MetadataRefresh.required(w["DOI"]))
          authors = Array(w["author"]).map do |a|
            MetadataRefresh.object(a)
            {"family" => a["family"], "given" => a["given"], "orcid" => a["ORCID"],
             "affiliations" => Array(a["affiliation"]).filter_map { |f| MetadataRefresh.object(f)["name"] }}
          end
          date = (w.dig("published","date-parts",0) || w.dig("posted","date-parts",0))
          row = {"source" => "crossref", "source_id" => id, "doi" => id, "pmid" => nil,
            "title" => MetadataRefresh.required(Array(w["title"]).first), "types" => [w["type"], w["subtype"]].compact,
            "publication_date" => date, "index_date" => w.dig("indexed","date-time")}
          yield row.merge(author_evidence(authors))
        end
        count += items.size
        break if count >= total
        raise SourceError, "search exceeded #{LIMIT}-record pilot limit" if count >= LIMIT
        raise SourceError, "incomplete Crossref search page" if items.empty? || data["next-cursor"].to_s.empty?
        # Crossref may return the same cursor for successive pages.
        cursor = data["next-cursor"]
      end
    end

    private

    def date_parts(node)
      return unless node
      value = node.at_xpath("MedlineDate")&.text
      value || %w[Year Month Day].filter_map { |part| node.at_xpath(part)&.text }.join(" ")
    end

    def author_evidence(authors)
      matches = authors.select do |a|
        a["orcid"].to_s.split("/").last == @orcid ||
          (a["family"].to_s.casecmp?(@family) && a["given"].to_s.downcase.start_with?(@given[0].downcase))
      end
      evidence = matches.map do |a|
        # Report only organizations relevant to matching, without contact details.
        organizations = Array(a["affiliations"]).flat_map { |aff| aff.scan(/University of Utah|Intermountain(?: Healthcare| Health(?: Care)?)?/i) }.uniq.sort
        {"family" => a["family"], "given" => a["given"], "orcid" => a["orcid"], "matching_organizations" => organizations}
      end
      reason = if evidence.any? { |a| a["orcid"].to_s.split("/").last == @orcid }
                 "named author has the public ORCID"
               elsif evidence.any? { |a| a["given"].to_s.split.first.to_s.casecmp?(@given) && !a["matching_organizations"].empty? }
                 "full given name, family and affiliation on the same author"
               else
                 "ambiguous author or affiliation; verify identity"
               end
      {"authors_reviewed" => evidence, "match_rationale" => reason}
    end

    def annotate(records)
      competing = MetadataReconciliation.competing_pubmed_ids(records.select { |row| row["source"] == "pubmed" })
      indexed = Hash.new { |h, k| h[k] = [] }
      records.each do |row|
        %w[doi pmid].each { |k| indexed[[k, row[k]]] << "#{row['source']}:#{row['source_id']}" unless row[k].to_s.empty? }
      end
      records.each do |row|
        related = []
        canonical = []
        %w[doi pmid].each do |k|
          next if row[k].to_s.empty?
          related.concat(indexed[[k, row[k]]])
          canonical.concat(@works.filter_map do |w|
            id = k == "doi" ? MetadataReconciliation.normalize_doi(w[k]) : MetadataReconciliation.normalize_pmid(w[k])
            w["id"] if id == row[k]
          end)
        end
        targets = canonical.uniq.sort
        row["canonical_targets"] = targets
        row.delete("competing_pmids")
        pmids = competing[MetadataReconciliation.normalize_doi(row["doi"])]
        row["competing_pmids"] = pmids if pmids
        row["review_status"] = if pmids || row.fetch("observed_dois", []).size > 1 then "conflicting identifiers"
                               elsif targets.empty? then "candidate"
                               elsif targets.size > 1 then "conflicting identifiers"
                               else
                                 target = @works.find { |w| w["id"] == targets.first }
                                 contradiction = %w[doi pmid].any? do |k|
                                   next false if row[k].to_s.empty? || target[k].to_s.empty?
                                   normalized = k == "doi" ? MetadataReconciliation.normalize_doi(target[k]) : MetadataReconciliation.normalize_pmid(target[k])
                                   normalized != row[k]
                                 end
                                 contradiction ? "conflicting identifiers" : "represented identifier"
                               end
        row["related_source_ids"] = (related.uniq - ["#{row['source']}:#{row['source_id']}"]).sort
      end
    end
  end
end
