#!/usr/bin/env ruby
# frozen_string_literal: true

require "date"
require "fileutils"
require "json"
require "net/http"
require "openssl"
require "optparse"
require "set"
require "time"
require "yaml"
require_relative "metadata_reconciliation"

module MetadataRefresh
  ROOT = File.expand_path("..", __dir__)
  CONTACT = "brian.locke@hsc.utah.edu"
  SELF_REPOSITORY = "reblocke/reblocke.github.io"
  EUTILS = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils"
  FILES = {"github" => ["github_repositories", "full_name"], "orcid" => ["orcid_works", "put_code"],
           "crossref" => ["crossref_works", "doi"], "pubmed" => ["pubmed_works", "pmid"]}.freeze

  class SourceError < StandardError
    attr_reader :status

    def initialize(message, status = nil)
      super(message)
      @status = status
    end
  end

  class Client
    def initialize(env = ENV, pause: ->(seconds) { sleep(seconds) })
      @env = env
      @pause = pause
      @limited_until = {}
    end

    def get(url, params = {}, headers = {}, xml: false)
      uri = URI(url)
      params = params.merge("api_key" => @env["NCBI_API_KEY"]) if uri.host == URI(EUTILS).host && !@env["NCBI_API_KEY"].to_s.empty?
      uri.query = URI.encode_www_form(params) unless params.empty?
      request = Net::HTTP::Get.new(uri)
      request["Accept"] = xml ? "application/xml" : "application/json"
      headers.each { |key, value| request[key] = value if value }
      body = perform(uri, request)
      xml ? body : parse(body)
    end

    def orcid_headers
      headers = {"Accept" => "application/vnd.orcid+json"}
      id, secret = @env.values_at("ORCID_CLIENT_ID", "ORCID_CLIENT_SECRET")
      return headers if id.to_s.empty? && secret.to_s.empty?
      raise SourceError, "incomplete ORCID credential configuration" if id.to_s.empty? || secret.to_s.empty?

      uri = URI("https://orcid.org/oauth/token")
      post = Net::HTTP::Post.new(uri)
      post["Accept"] = "application/json"
      post.set_form_data("client_id" => id, "client_secret" => secret, "grant_type" => "client_credentials", "scope" => "/read-public")
      token = parse(perform(uri, post))["access_token"]
      raise SourceError, "ORCID returned no access token" if token.to_s.empty?
      headers.merge("Authorization" => "Bearer #{token}")
    end

    def github_headers
      headers = {"X-GitHub-Api-Version" => "2022-11-28"}
      headers["Authorization"] = "Bearer #{@env['GITHUB_TOKEN']}" unless @env["GITHUB_TOKEN"].to_s.empty?
      headers
    end

    private

    def perform(uri, request)
      until_time, limited_status = @limited_until[uri.host]
      raise SourceError.new("HTTP #{limited_status} (rate limit)", limited_status) if until_time && until_time > Time.now
      request["User-Agent"] = "reblocke-academic-site/1.0 (mailto:#{CONTACT})"
      3.times do |attempt|
        begin
          @pause.call(0.35) if uri.host == URI(EUTILS).host
          response = transmit(uri, request)
          return response.body if response.is_a?(Net::HTTPSuccess)
          status = response.code.to_i
          if status == 301 && uri.host == "api.github.com" && uri.path.match?(%r{\A/repos/[^/]+/[^/]+\z})
            location = response["Location"].to_s
            if location.match?(%r{\Ahttps://api\.github\.com/repositories/[1-9]\d*\z})
              destination = URI(location)
              redirected = Net::HTTP::Get.new(destination, request.to_hash.transform_values(&:first))
              begin
                body = perform(destination, redirected)
              rescue SourceError
                raise SourceError, "could not verify redirected repository"
              end
              details = MetadataRefresh.object(parse(body))
              unless details["id"].is_a?(Integer) && details["id"].to_s == destination.path.split("/").last
                raise SourceError, "redirected repository ID mismatch"
              end
              return body
            end
          end
          error = SourceError.new("HTTP #{status}", status)
          limited = status == 429 || (status == 403 && (response["X-RateLimit-Remaining"] == "0" || response["Retry-After"]))
          raise error unless limited || status.between?(500, 599)
          delay = retry_delay(response, 2**attempt)
          if attempt == 2 || delay > 30
            @limited_until[uri.host] = [Time.now + delay, status] if limited
            raise error
          end
        rescue Timeout::Error, SocketError, SystemCallError, IOError, OpenSSL::SSL::SSLError
          # Never include URLs, query strings, response bodies, or headers in reports.
          raise SourceError, "network request failed" if attempt == 2
          delay = 2**attempt
        end
        @pause.call(delay)
      end
    end

    def retry_delay(response, fallback)
      now = Time.now
      delays = []
      if response["X-RateLimit-Remaining"] == "0" && response["X-RateLimit-Reset"].to_s.match?(/\A\d+\z/)
        delays << response["X-RateLimit-Reset"].to_i - now.to_i
      end
      value = response["Retry-After"]
      if value.to_s.match?(/\A\d+\z/)
        delays << value.to_i
      elsif value
        delays << (Time.httpdate(value) - now).ceil
      end
      [delays.max || fallback, 0].max
    rescue ArgumentError
      [delays.max || fallback, 0].max
    end

    def transmit(uri, request)
      Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 30,
                      max_retries: 0) { |http| http.request(request) }
    end

    def parse(body)
      result = JSON.parse(body)
      raise SourceError, "invalid JSON response shape" unless result.is_a?(Hash) || result.is_a?(Array)
      result
    rescue JSON::ParserError
      raise SourceError, "invalid JSON response"
    end
  end

  def self.array(value)
    raise SourceError, "incomplete source response" unless value.is_a?(Array)
    value
  end

  def self.object(value)
    raise SourceError, "incomplete source record" unless value.is_a?(Hash)
    value
  end

  def self.required(value)
    raise SourceError, "incomplete source record" unless (value.is_a?(String) && !value.strip.empty?) || value.is_a?(Integer)
    value
  end

  def self.path(dir, name) = File.join(dir, "#{name}.generated.json")

  def self.read(dir, name, default)
    file = path(dir, name)
    File.exist?(file) ? JSON.parse(File.read(file)) : default
  end

  def self.write(dir, name, data)
    FileUtils.mkdir_p(dir)
    File.write(path(dir, name), MetadataReconciliation.stable_pretty_json(data) + "\n")
  end

  # Only source data validated during this run may replace the corresponding cached row.
  class Snapshot
    attr_reader :issues, :old, :fresh

    def initialize(records, key)
      @key = key
      @old = records.to_h { |row| [row.fetch(key), row] }
      @fresh = {}
      @seen = Set.new
      @retained = {}
      @issues = []
      @outside_coverage = []
    end

    def add(row, check_missing: [])
      id = row.fetch(@key)
      unless @seen.add?(id)
        @fresh.delete(id)
        issue(id, "duplicate source identifier")
        raise SourceError, "duplicate source identifier"
      end
      missing = check_missing.select { |k| !@old.dig(id, k).to_s.empty? && row[k].to_s.empty? }
      unless missing.empty?
        issue(id, "previously available fields missing: #{missing.join(', ')}")
        @issues.last["observed_record"] = row
        return
      end
      @fresh[id] = row
    end

    def issue(id, reason, all: false)
      cached = all ? @old : @old.slice(id)
      @retained.merge!(cached)
      @issues << {"id" => id, "reason" => reason, "retained" => !cached.empty?}
    end

    def outside_coverage(id, agency)
      @outside_coverage << {"id" => id, "registration_agency" => agency}
    end

    def rows
      @retained.merge(@fresh).sort_by { |id, _| id }.map(&:last)
    end

    def missing_ids = @old.keys - @seen.to_a - @issues.map { |i| i["id"] }

    def status
      state = if @issues.empty?
                "complete"
              elsif !@fresh.empty?
                "partial"
              elsif !@retained.empty?
                "stale"
              else
                "failed"
              end
      status = {"state" => state, "record_count" => rows.size, "issues" => @issues.sort_by { |i| [i["id"].to_s, i["reason"]] }}
      status["outside_coverage"] = @outside_coverage.sort_by { |r| r["id"] } unless @outside_coverage.empty?
      status
    end

    def changes
      current = rows.to_h { |row| [row.fetch(@key), row] }
      {"added" => (current.keys - @old.keys).sort, "removed" => (@old.keys - current.keys).sort,
       "changed" => (current.keys & @old.keys).select { |id| current[id] != @old[id] }.sort}
    end
  end

  class Harvest
    def initialize(client, person, work)
      @client, @person = client, person
      @works = work.fetch("items") + work.fetch("repositories")
    end

    def github(snapshot)
      headers = @client.github_headers
      (1..).each do |page|
        payload = MetadataRefresh.array(@client.get("https://api.github.com/users/reblocke/repos",
          {"type" => "owner", "sort" => "full_name", "per_page" => 100, "page" => page}, headers))
        payload.each do |repo|
          MetadataRefresh.object(repo)
          next unless repo.fetch("private") == false && repo.dig("owner", "login") == "reblocke"
          id = MetadataRefresh.required(repo.fetch("full_name"))
          begin
            release = @client.get("https://api.github.com/repos/#{id}/releases/latest", {}, headers).fetch("tag_name")
          rescue SourceError, KeyError => error
            if error.is_a?(SourceError) && error.status == 404
              release = nil
            else
              snapshot.issue(id, "release lookup: #{MetadataRefresh.reason(error)}")
              release = snapshot.old.dig(id, "latest_release")
            end
          end
          snapshot.add({"repository_id" => repo.fetch("id"), "full_name" => id, "description" => repo["description"], "html_url" => repo.fetch("html_url"),
            "visibility" => "public", "archived" => repo["archived"], "fork" => repo["fork"],
            "topics" => Array(repo["topics"]).sort, "primary_language" => repo["language"],
            "default_branch" => repo["default_branch"], "latest_release" => release, "created_at" => repo["created_at"],
            "updated_at" => id == SELF_REPOSITORY ? nil : repo["updated_at"]})
        end
        break if payload.size < 100
      end
      confirmed_rename = lambda do |old_name, details|
        new_name = details["full_name"]
        repo_id = details["id"]
        cached_id = snapshot.old.fetch(old_name)["repository_id"]
        details["private"] == false && details.dig("owner", "login") == "reblocke" &&
          new_name != old_name && repo_id.is_a?(Integer) && repo_id.positive? &&
          (cached_id.nil? || cached_id == repo_id) && snapshot.fresh.dig(new_name, "repository_id") == repo_id
      end
      confirm_absences(snapshot, headers, confirmed_rename: confirmed_rename) { |name| "https://api.github.com/repos/#{name}" }
    end

    def orcid(snapshot)
      id = @person.fetch("schema").fetch("orcid_id")
      headers = @client.orcid_headers
      data = @client.get("https://pub.orcid.org/v3.0/#{id}/works", {}, headers)
      MetadataRefresh.array(data.fetch("group")).each do |group|
        MetadataRefresh.object(group)
        summaries = MetadataRefresh.array(group.fetch("work-summary"))
        codes = summaries.map { |s| MetadataRefresh.object(s)["put-code"] }
        if codes.empty? || codes.uniq != codes || codes.any? { |code| !code.is_a?(Integer) || !code.positive? }
          raise SourceError, "invalid ORCID work group"
        end
        code = (codes & snapshot.old.keys).min || codes.min
        entry = summaries.find { |s| s["put-code"] == code }
        begin
          observed = orcid_identifiers(group)
          conflict = observed.find { |_kind, values| values.size > 1 }
          if conflict
            snapshot.issue(code, "conflicting #{conflict.first} identifiers")
            snapshot.issues.last["observed_identifiers"] = conflict.last
            next
          end
          ids = observed.transform_values(&:first)
          missing = ids.keys.select { |key| snapshot.old.dig(code, key) && !ids[key] }
          unless missing.empty?
            codes.each do |member|
              detail = MetadataRefresh.object(@client.get("https://pub.orcid.org/v3.0/#{id}/work/#{member}", {}, headers))
              verified = orcid_identifiers(detail)
              unless detail["put-code"] == member && missing.all? { |key| verified[key].empty? }
                raise SourceError, "ORCID identifier removal unconfirmed"
              end
            end
          end
        rescue SourceError, KeyError, TypeError => error
          snapshot.issue(code, MetadataRefresh.reason(error))
          next
        end
        snapshot.add({"put_code" => MetadataRefresh.required(entry["put-code"]), "title" => MetadataRefresh.required(entry.dig("title","title","value")),
          "type" => entry.fetch("type"), "year" => entry.dig("publication-date","year","value")&.to_i,
          "doi" => ids["doi"], "pmid" => ids["pmid"], "url" => entry.dig("url","value"),
          "last_modified" => entry.dig("last-modified-date","value")})
      end
      confirm_absences(snapshot, headers) { |code| "https://pub.orcid.org/v3.0/#{id}/work/#{code}" }
    end

    def orcid_identifiers(work)
      container = MetadataRefresh.object(work.fetch("external-ids"))
      external = MetadataRefresh.array(container.fetch("external-id"))
      values = {"doi" => [], "pmid" => []}
      external.each do |entry|
        kind = MetadataRefresh.object(entry).fetch("external-id-type")
        next unless values.key?(kind)
        next if %w[part-of version-of funded-by].include?(entry["external-id-relationship"])
        value = MetadataRefresh.required(entry.fetch("external-id-value"))
        normalized = MetadataReconciliation.identifier({kind => value}, kind)
        raise SourceError, "empty ORCID identifier" if normalized.empty?
        values[kind] << normalized
      end
      values.transform_values { |identifiers| identifiers.uniq.sort }
    end

    def confirm_absences(snapshot, headers, confirmed_rename: nil)
      missing = snapshot.missing_ids
      return if missing.empty?
      raise SourceError, "listing omitted all previously known records" if snapshot.fresh.empty?
      missing.each do |id|
        begin
          details = MetadataRefresh.object(@client.get(yield(id), {}, headers))
          next if confirmed_rename && confirmed_rename.call(id, details)
          snapshot.issue(id, "listed previously; individual record still exists") unless details["private"] == true
        rescue SourceError => e
          # An individual 404/410 confirms the record is no longer publicly available.
          snapshot.issue(id, "could not confirm removal: #{e.message}") unless [404, 410].include?(e.status)
        end
      end
    end

    def identifiers(orcid, field)
      (@works + orcid).filter_map { |w| w[field] }.map { |id| field == "doi" ? MetadataReconciliation.normalize_doi(id) : MetadataReconciliation.normalize_pmid(id) }.reject(&:empty?).uniq.sort
    end

    def crossref(snapshot, orcid)
      identifiers(orcid, "doi").each do |doi|
        begin
          message = MetadataRefresh.object(@client.get("https://api.crossref.org/works/#{CGI.escape(doi)}", {"mailto" => CONTACT}).fetch("message"))
          if MetadataReconciliation.normalize_doi(message["DOI"]) != doi
            snapshot.issue(doi, "returned DOI differs from requested DOI")
            snapshot.issues.last["observed_identifier"] = message["DOI"]
            next
          end
          authors = Array(message["author"]).map { |a| [MetadataRefresh.object(a)["family"] || a["name"], a["given"]].compact.join(", ") }.join("; ")
          year = %w[published-print published-online posted published].filter_map { |k| message.dig(k,"date-parts",0,0) }.first
          snapshot.add({"doi" => doi, "title" => MetadataRefresh.required(Array(message["title"]).first), "authors" => authors,
            "venue" => Array(message["container-title"]).first, "year" => year, "type" => message.fetch("type"), "url" => message["URL"]},
            check_missing: %w[authors venue year])
        rescue SourceError, KeyError, TypeError => e
          if e.is_a?(SourceError) && e.status == 404 && !snapshot.old.key?(doi)
            # A documented registration with another agency is outside Crossref's coverage.
            begin
              registration = MetadataRefresh.array(@client.get("https://doi.org/ra/#{doi}")).find do |row|
                MetadataReconciliation.normalize_doi(MetadataRefresh.object(row)["DOI"]) == doi
              end
              agency = registration && registration["RA"]
              if !agency.to_s.empty? && !agency.casecmp?("Crossref")
                snapshot.outside_coverage(doi, agency)
                next
              end
            rescue SourceError, TypeError, KeyError
              # Preserve the original failed lookup when registration cannot be established.
            end
          end
          snapshot.issue(doi, MetadataRefresh.reason(e))
        end
      end
    end

    def pubmed(snapshot, orcid)
      identifiers(orcid, "pmid").each_slice(100) do |ids|
        begin
          result = MetadataRefresh.object(@client.get("#{EUTILS}/esummary.fcgi", {"db" => "pubmed", "retmode" => "json", "id" => ids.join(",")}).fetch("result"))
          listed = MetadataRefresh.array(result.fetch("uids"))
          ids.each do |id|
            record = result[id]
            unless listed.include?(id) && record.is_a?(Hash) && record["uid"] == id && !record["error"] && !record["title"].to_s.empty?
              snapshot.issue(id, "requested PMID missing or incomplete")
              next
            end
            ids_by_type = Array(record["articleids"]).group_by { |v| MetadataRefresh.object(v).fetch("idtype") }
            identifiers = {}
            %w[doi pmc pubmed].each do |kind|
              values = Array(ids_by_type[kind]).map do |i|
                kind == "doi" ? MetadataReconciliation.normalize_doi(i["value"]) : i["value"].to_s.strip
              end.reject(&:empty?).uniq.sort
              if values.size > 1 || (kind == "pubmed" && !values.empty? && values != [id])
                snapshot.issue(id, "conflicting #{kind} identifiers")
                snapshot.issues.last["observed_identifiers"] = values
                break
              end
              identifiers[kind] = values.first
            end
            next unless identifiers.key?("pubmed")
            snapshot.add({"pmid" => id, "pmcid" => identifiers["pmc"], "doi" => identifiers["doi"],
              "title" => record["title"], "venue" => record["fulljournalname"], "pubdate" => record["pubdate"],
              "epubdate" => record["epubdate"], "venue_abbreviation" => record["source"]}, check_missing: %w[doi pmcid venue pubdate epubdate])
          end
        rescue SourceError, KeyError, TypeError => e
          ids.each { |id| snapshot.issue(id, MetadataRefresh.reason(e)) }
        end
      end
    end
  end

  def self.reason(error)
    error.is_a?(SourceError) ? error.message : "malformed source response"
  end

  def self.run(root: ROOT, client: Client.new, discover: false, today: Date.today)
    dir = File.join(root, "_data/external")
    work = YAML.safe_load_file(File.join(root, "_data/work.yml"), aliases: false)
    person = YAML.safe_load_file(File.join(root, "_data/person.yml"), aliases: false)
    harvest = Harvest.new(client, person, work)
    snapshots = {}
    summary = {}
    statuses = {}
    FILES.each do |name, (file, key)|
      snapshot = Snapshot.new(read(dir, file, []), key)
      snapshots[name] = snapshot
      begin
        case name
        when "github" then harvest.github(snapshot)
        when "orcid" then harvest.orcid(snapshot)
        when "crossref" then harvest.crossref(snapshot, snapshots.fetch("orcid").rows)
        when "pubmed" then harvest.pubmed(snapshot, snapshots.fetch("orcid").rows)
        end
      rescue SourceError, KeyError, TypeError => e
        snapshot.issue("source", reason(e), all: true)
      end
      # A missing ORCID listing can also make the downstream lookup set incomplete.
      if %w[crossref pubmed].include?(name) && statuses.fetch("orcid")["state"] != "complete"
        snapshot.issue("orcid", "identifier list may be incomplete", all: true)
      end
      rows = snapshot.rows
      rows.sort_by! { |r| [r["doi"].to_s, r["put_code"].to_i] } if name == "orcid"
      rows.sort_by! { |r| r["pmid"].to_i } if name == "pubmed"
      rows.sort_by! { |r| r["full_name"].downcase } if name == "github"
      write(dir, file, rows)
      summary[name] = snapshot.changes
      statuses[name] = snapshot.status
    end
    if discover
      discovery = Discovery.new(client, person, work, today).run(read(dir, "discovery", {}))
      write(dir, "discovery", discovery)
      discovery.fetch("sources").each { |name, s| statuses["discovery_#{name}"] = s }
    end
    write(dir, "refresh_summary", summary.merge("sources" => statuses, "discovery_requested" => discover))
    statuses.each { |name, s| puts "#{name}: #{s['record_count']} records, #{s['state']}" }
  end
end

require_relative "publication_discovery"
if $PROGRAM_NAME == __FILE__
  options = {}
  OptionParser.new do |p|
    p.on("--discover", "Search recent PubMed index entries and Crossref deposits for review") { options[:discover] = true }
    p.on("--through DATE", "UTC end date for discovery (YYYY-MM-DD)") { |date| options[:today] = Date.iso8601(date) }
  end.parse!
  abort "Unexpected argument(s)" unless ARGV.empty?
  MetadataRefresh.run(**options)
end
