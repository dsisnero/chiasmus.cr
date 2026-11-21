# Ported from vendor/chiasmus/src/search/engine.ts
#
# Search engine: build an embedding corpus from a CodeGraph + source,
# run a semantic query via a pluggable embedding adapter (Crig::EmbeddingModelDyn),
# return top-K hits.

require "../graph/types"
require "../graph/chunking"
require "../utils/deadline"
require "./embedding_cache"
require "./vector_store"

module Chiasmus
  module Search
    SNIPPET_LINES =    6
    MAX_TEXT_LEN  = 2000

    record SearchCorpusEntry,
      id : String,
      name : String,
      file : String,
      line : Int32,
      line_end : Int32,
      signature : String?,
      leading_doc : String?,
      text : String

    record SearchHit,
      id : String,
      name : String,
      file : String,
      line : Int32,
      line_end : Int32,
      signature : String?,
      leading_doc : String?,
      score : Float64

    module SearchEngine
      extend self

      # Upstream sends every uncached corpus text in one adapter call. That is
      # fine for a handful of symbols but not for a 500-file directory search:
      # one request can carry thousands of 2 000-character documents, which
      # stalls a local Ollama and exceeds the provider input caps of hosted
      # APIs. Requests are chunked by count and size instead, and every request
      # carries a deadline so a wedged endpoint fails the search instead of
      # hanging the MCP call.
      DEFAULT_BATCH_DOCUMENTS =     96
      DEFAULT_BATCH_CHARS     = 96_000
      DEFAULT_REQUEST_TIMEOUT = 60.seconds
      DEFAULT_TOTAL_BUDGET    = 300.seconds
      CACHE_SAVE_INTERVAL     = 30.seconds

      record EmbeddingLimits,
        batch_documents : Int32 = DEFAULT_BATCH_DOCUMENTS,
        batch_chars : Int32 = DEFAULT_BATCH_CHARS,
        request_timeout : Time::Span = DEFAULT_REQUEST_TIMEOUT,
        total_budget : Time::Span = DEFAULT_TOTAL_BUDGET do
        def self.from_env : self
          new(
            batch_documents: positive_env("CHIASMUS_SEARCH_BATCH_DOCUMENTS") || DEFAULT_BATCH_DOCUMENTS,
            request_timeout: Utils::Deadline.from_env("CHIASMUS_EMBED_TIMEOUT_MS", DEFAULT_REQUEST_TIMEOUT),
            total_budget: Utils::Deadline.from_env("CHIASMUS_SEARCH_TIMEOUT_MS", DEFAULT_TOTAL_BUDGET),
          )
        end

        private def self.positive_env(name : String) : Int32?
          value = ENV[name]?.try(&.strip).try(&.to_i?)
          value && value > 0 ? value : nil
        end
      end

      def build_search_corpus(
        graph : Graph::CodeGraph,
        files : Hash(String, String),
      ) : Array(SearchCorpusEntry)
        out = [] of SearchCorpusEntry
        file_doc = extract_file_docs(graph)
        chunk_cache = Hash(String, Array(Graph::Chunking::CodeChunk)).new

        graph.defines.each do |definition|
          next unless definition.kind.function? || definition.kind.method?
          content = files[definition.file]?
          next unless content

          doc = file_doc[definition.file]?
          snippet = snippet_for_define(definition, content, chunk_cache)
          parts = [definition.name] of String
          if signature = definition.signature
            parts << signature
          end
          if doc
            parts << doc
          end
          parts << snippet
          text = parts.join("\n")[0, MAX_TEXT_LEN]

          out << SearchCorpusEntry.new(
            id: make_entry_id(definition),
            name: definition.name,
            file: definition.file,
            line: definition.span.start_line,
            line_end: definition.span.end_line,
            signature: definition.signature,
            leading_doc: doc,
            text: text,
          )
        end

        out
      end

      # Run semantic search using Crig's embedding model for vector generation.
      # Uses linear-scan cosine similarity internally (fine for repos under ~10k
      # callable defines). Prefer Crig::InMemoryVectorStore for larger corpora.
      # Hits plus non-fatal problems (for example a partial corpus because the
      # provider ran out of budget). `run_search` keeps upstream's hits-only
      # signature for parity; the tool uses this to surface warnings.
      record SearchReport,
        hits : Array(SearchHit),
        warnings : Array(String)

      def run_search(
        query : String,
        corpus : Array(SearchCorpusEntry),
        model : Crig::Embeddings::EmbeddingModel,
        top_k : Int32,
        cache : EmbeddingCache? = nil,
        limits : EmbeddingLimits = EmbeddingLimits.from_env,
      ) : Array(SearchHit)
        run_search_report(query, corpus, model, top_k, cache, limits).hits
      end

      def run_search_report(
        query : String,
        corpus : Array(SearchCorpusEntry),
        model : Crig::Embeddings::EmbeddingModel,
        top_k : Int32,
        cache : EmbeddingCache? = nil,
        limits : EmbeddingLimits = EmbeddingLimits.from_env,
      ) : SearchReport
        return SearchReport.new([] of SearchHit, [] of String) if corpus.empty?

        dim = model.ndims

        # Collect texts to embed, using cache for hits
        to_embed = [] of String
        to_embed_idx = [] of Int32
        vectors = Array(Array(Float64)?).new(corpus.size, nil)

        corpus.each_with_index do |entry, i|
          hit = cache.try(&.get(entry.text))
          if hit && hit.size == dim
            vectors[i] = hit
          else
            to_embed << entry.text
            to_embed_idx << i
          end
        end

        warnings = [] of String
        budget = Utils::Deadline::Budget.new(limits.total_budget)

        # Embed the query first. Upstream embeds the corpus first, but the query
        # vector is the one thing the ranking cannot do without: computing it up
        # front means an exhausted corpus budget still yields partial hits
        # instead of discarding the whole call. Vector values are identical.
        query_vec = bounded_embed(limits.request_timeout, budget, "Embedding the query") do
          model.embed_text(query).vec
        end

        # Embed missing texts via Crig model, one bounded request per batch so
        # completed work is cached before the next batch starts. A budget or
        # batch timeout leaves a partial corpus rather than failing the search.
        unless to_embed.empty?
          if partial = embed_missing(model, to_embed, to_embed_idx, vectors, cache, limits, budget)
            warnings << partial
          end
        end

        # Keep the store as the single dimension-validation and cosine-search
        # boundary, matching upstream's VectorStore contract.
        store = VectorStore.new(dim)
        vectors.each_with_index do |vec, i|
          next unless vec
          store.add(VectorRecord.new(id: corpus[i].id, vector: vec))
        end
        by_id = corpus.each_with_object(Hash(String, SearchCorpusEntry).new) do |entry, entries|
          entries[entry.id] = entry
        end
        hits = store.search(query_vec, top_k).compact_map do |hit|
          entry = by_id[hit.id]?
          next unless entry
          SearchHit.new(
            id: entry.id,
            name: entry.name,
            file: entry.file,
            line: entry.line,
            line_end: entry.line_end,
            signature: entry.signature,
            leading_doc: entry.leading_doc,
            score: hit.score,
          )
        end

        SearchReport.new(hits, warnings)
      end

      private def make_entry_id(d : Graph::DefinesFact) : String
        "#{d.file}##{d.name}##{d.span.start_line}"
      end

      private def embed_missing(
        model : Crig::Embeddings::EmbeddingModel,
        texts : Array(String),
        indexes : Array(Int32),
        vectors : Array(Array(Float64)?),
        cache : EmbeddingCache?,
        limits : EmbeddingLimits,
        budget : Utils::Deadline::Budget,
      ) : String?
        batches = build_batches(texts, documents_per_batch(model, limits), limits.batch_chars)
        embedded = 0
        last_saved = Time.instant
        last_duration = Time::Span.zero
        warning = nil.as(String?)

        batches.each_with_index do |(offset, size), index|
          if budget.expired?
            warning = partial_warning(embedded, texts.size, "the #{Utils::Deadline.format_span(budget.total)} search budget expired")
            break
          end

          # Do not start a batch the remaining budget cannot fit: abandoning it
          # mid-request wastes provider work and leaves the request in flight.
          if !last_duration.zero? && budget.remaining < last_duration
            warning = partial_warning(embedded, texts.size, "the remaining budget cannot fit another #{size}-symbol batch")
            break
          end

          batch = texts[offset, size]
          description = "Embedding batch #{index + 1} of #{batches.size} (#{size} symbols)"
          batch_started = Time.instant
          embeddings = bounded_embed(limits.request_timeout, budget, description) do
            model.embed_texts(batch)
          end
          last_duration = Time.instant - batch_started

          embeddings.each_with_index do |embedding, position|
            vector = embedding.vec.dup
            vectors[indexes[offset + position]] = vector
            cache.try(&.put(batch[position], vector))
          end
          embedded += size

          # Persist progress so a client-side timeout or a later run resumes
          # instead of re-embedding the whole corpus.
          if cache && (Time.instant - last_saved) >= CACHE_SAVE_INTERVAL
            cache.save
            last_saved = Time.instant
          end
        rescue ex : Utils::Deadline::Exceeded
          # Nothing usable yet: a dead or misconfigured provider must not look
          # like a successful empty search.
          raise ex if embedded == 0

          warning = partial_warning(embedded, texts.size, ex.message || "the provider timed out")
          break
        end

        warning
      end

      private def partial_warning(embedded : Int32, total : Int32, reason : String) : String
        "partial results: embedded #{embedded} of #{total} symbols (#{reason}). " \
        "Completed embeddings are cached; re-run the search to continue."
      end

      # One request may never exceed the model's own document cap.
      private def documents_per_batch(model : Crig::Embeddings::EmbeddingModel, limits : EmbeddingLimits) : Int32
        documents = limits.batch_documents
        model_max = model.max_documents
        documents = model_max if model_max > 0 && model_max < documents
        documents < 1 ? 1 : documents
      end

      private def build_batches(texts : Array(String), max_documents : Int32, max_chars : Int32) : Array({Int32, Int32})
        batches = [] of {Int32, Int32}
        offset = 0

        while offset < texts.size
          size = 0
          chars = 0
          while offset + size < texts.size && size < max_documents
            candidate = texts[offset + size].size
            break if size > 0 && chars + candidate > max_chars
            chars += candidate
            size += 1
          end

          batches << {offset, size}
          offset += size
        end

        batches
      end

      private def bounded_embed(
        cap : Time::Span,
        budget : Utils::Deadline::Budget,
        description : String,
        &block : -> T
      ) : T forall T
        if budget.expired?
          raise Utils::Deadline::Exceeded.new(
            "#{description} skipped: the #{Utils::Deadline.format_span(budget.total)} search budget is exhausted"
          )
        end

        Utils::Deadline.run(budget.slice(cap), description, &block)
      end

      private def snippet_around(source : String, start_line : Int32) : String
        lines = source.lines
        start = Math.max(0, start_line - 1)
        finish = Math.min(lines.size, start + SNIPPET_LINES)
        lines[start...finish].join
      end

      private def snippet_for_define(
        define : Graph::DefinesFact,
        source : String,
        chunk_cache : Hash(String, Array(Graph::Chunking::CodeChunk)),
      ) : String
        chunks = chunk_cache[define.file]? || begin
          computed = Graph::Chunking.chunk_source(source, define.file, MAX_TEXT_LEN)
          chunk_cache[define.file] = computed
          computed
        rescue
          [] of Graph::Chunking::CodeChunk
        end

        chunk = chunks.find do |candidate|
          line = define.span.start_line
          candidate.span.start_line <= line && line <= candidate.span.end_line
        end
        return snippet_around(source, define.span.start_line) unless chunk

        chunk_parts = [] of String
        unless chunk.context.context_path.empty?
          chunk_parts << chunk.context.context_path.join("::")
        end
        unless chunk.context.comments.empty?
          chunk_parts << chunk.context.comments.map(&.text).join("\n")
        end
        body = if chunk.context.symbols_defined.size > 1 ||
                  chunk.span.start_line < define.span.start_line ||
                  define.span.end_line < chunk.span.end_line
                 snippet_between(source, define.span.start_line, define.span.end_line)
               else
                 chunk.content
               end
        chunk_parts << body
        chunk_parts.join("\n")
      end

      private def snippet_between(source : String, start_line : Int32, end_line : Int32) : String
        lines = source.lines
        start = Math.max(0, start_line - 1)
        finish = Math.min(lines.size, end_line)
        lines[start...finish].join
      end

      private def extract_file_docs(graph : Graph::CodeGraph) : Hash(String, String)
        docs = Hash(String, String).new
        graph.files.try &.each do |file_node|
          if doc = file_node.file_doc
            docs[file_node.path] = doc
          end
        end
        docs
      end
    end
  end
end
