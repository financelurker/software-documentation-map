# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Build do
  @moduledoc """
  The build step: snapshot + configuration → map → outputs.

  The build reads only the snapshot and the configuration. It never uses the
  network, the clock or the environment, so the same snapshot, configuration
  and SDMap version give byte-identical outputs.

  1. Every configured source must have an entry of the same type in the
     snapshot.
  2. Analyzers run one at a time. Each gets the dialects
     (`SdmapSdk.Dialect`) SDMap knows, except those with `"enabled": false`,
     sorted by type, with their options from the configuration; an
     analyzer of a base language, such as `html`, runs those of its
     language where they apply. Every analyzer SDMap knows is a candidate,
     except those with `"enabled": false`. They run in the order that
     follows from what each provides, reads and requires
     (`SdmapCore.Order`), together with SDMap's own `matches` links
     (`SdmapCore.Matches`), which join the contracts whose address
     patterns overlap once every analyzer that provides contracts has
     run. When its turn comes, an analyzer runs if its required analyzers
     have run and it is listed in the configuration or applies to what
     was found so far (`c:SdmapSdk.Analyzer.applies?/1`). Each analyzer
     runs at most once, and the order depends only on the analyzers.
     Each gets the elements and links found so far,
     sorted as in a map. The map records every analyzer with the version
     of its plugin and whether it ran, failed, was skipped (listed, but a
     required analyzer did not run), was excluded or did not apply.
  3. A contribution is checked before it is merged: element ids must match
     type, source and key; sources, parents and link ends must exist; ids
     must be new. Enrichments may only name elements of earlier analyzers
     and only add layers, new attributes and entries of `diagnostics`,
     `graph`, `steps`, `containers` and `stored_as` (see `SdmapSdk.Enrichment`). Every element
     type, link type and enriched attribute or layer must be one the analyzer provides
     (`c:SdmapSdk.Analyzer.provides/0`). A
     failing or crashing analyzer (`SdmapCore.Isolated`), or an invalid
     contribution, is reported and left out; the build goes on. Analyzers
     that require it are skipped.

     Steps 2 and 3 are skipped if the map cache (`SdmapCore.MapCache`) has
     their result for the same snapshot, configuration and code; otherwise
     their result is put into the cache. Either way the map is the same.
     Then the inferencers that the configuration lists estimate what the
     sources do not say for certain (`SdmapCore.Infer`); their estimates go
     into the map's `inferences`, apart from the facts. Without listed
     inferencers, the map has neither `inferencers` nor `inferences`.
  4. The map is checked against the specification.
  5. Each output gets the whole map and the views (see `views/3`).
     `SdmapCore.Writer` writes the files. An output that would write the
     same files again, which its directory still holds, is kept as it is
     (`SdmapCore.OutputCache`). The names of the views go into the cache
     for the shell completion (`SdmapCore.ViewNames`).
  """

  require Logger

  @layer_name ~r/\A[a-z][a-z0-9_-]{0,63}\z/
  # The attributes that an enrichment may add to (see `SdmapSdk.Enrichment`).
  @appendable "diagnostics"
  @joined "graph"
  @steps "steps"
  @containers "containers"
  @stored_as "stored_as"
  # How many bytes of snapshot items the analysis keeps once read.
  @read_cache_bytes 2 * 1024 * 1024 * 1024

  alias SdmapCore.{
    Config,
    Infer,
    Isolated,
    MapCache,
    Matches,
    Order,
    OutputCache,
    Plugins,
    QueryStore,
    Snapshot,
    ViewNames,
    Writer
  }

  alias SdmapSdk.Analyzer.{Contribution, Input, SnapshotSource}
  alias SdmapSdk.{Containers, Diagnostic, Element, Enrichment, Graph, Link, Steps, Ui}

  @typedoc """
  What a build reports through its option `progress` as it goes, for a
  progress display; none of it reaches the map or an output:

    * `{:cache, :keyed}` once the key of the map cache is known, then
      `{:cache, :hit | :miss}`: whether the analysis comes from the map
      cache (only with a cache);
    * `{:analyzers, total}`: the number of analyzers that may run, before
      the first one starts; those that do not apply only show at the end;
    * `{:analyzer, type, :started}`, then any number of
      `{:analyzer, type, {:progress, done, total, unit}}` and, for its
      `nested` progress, `{:analyzer, type, {:progress, name, done, total,
      unit}}` (see `SdmapSdk.Analyzer.Input`), then `{:analyzer, type, {:done,
      diagnostics}}` or `{:analyzer, type, {:failed, diagnostics}}`, with
      the analyzer's own diagnostics;
    * `{:map, :started}`: the map document is built and checked, with
      `{:map, {:checking, done, total}}` over its elements and links (about
      a hundred times at most); then
      `{:map, {:built, elements, links, diagnostics}}` with the numbers of
      its elements and links and all diagnostics of the map so far,
      including those of the analyzers;
    * `{:outputs, total}`, then for each output `{:output, dir, :started}`,
      any number of `{:output, dir, {:progress, done, total, unit}}` from
      the output (see `SdmapSdk.Output.Input`), and `{:output, dir, :written
      | :kept | :failed}`.

  Analyzers that run at the same time (see `SdmapCore.Order.batches/2`)
  report their start and progress as they go, interleaved; their `:done`
  or `:failed` come in the order of the plan. Outputs, too, render at the
  same time and interleave their start and progress; their `:written`,
  `:kept` or `:failed` come in the configured order. The start and
  progress of an analyzer or output may come from any process; the rest
  comes from the process that runs the build.
  """
  @type event ::
          {:cache, :keyed | :hit | :miss}
          | {:analyzers, non_neg_integer()}
          | {:analyzer, String.t(),
             :started
             | {:progress, non_neg_integer(), pos_integer(), String.t()}
             | {:progress, String.t(), non_neg_integer(), pos_integer(), String.t()}
             | {:done | :failed, [Diagnostic.t()]}}
          | {:map,
             :started
             | {:checking, non_neg_integer(), pos_integer()}
             | {:built, non_neg_integer(), non_neg_integer(), [Diagnostic.t()]}}
          | {:outputs, non_neg_integer()}
          | {:output, Path.t(),
             :started
             | {:progress, non_neg_integer(), pos_integer(), String.t()}
             | :written
             | :kept
             | :failed}

  @typedoc """
  What happened: the map document, the diagnostics, the output
  directories written or kept, and of these the ones kept as they were
  (see `SdmapCore.OutputCache`).
  """
  @type report :: %{
          map: map(),
          diagnostics: [Diagnostic.t()],
          outputs: [Path.t()],
          kept: [Path.t()]
        }

  @typedoc """
  The map without outputs: the map document, its elements, links and
  estimates, what its calls run (see `SdmapReach.CallTargets`), the diagnostics of the analyzers and inferencers, and the
  map's cache key (`nil` without a cache).
  """
  @type built :: %{
          map: map(),
          elements: [Element.t()],
          links: [Link.t()],
          call_targets: SdmapReach.CallTargets.t(),
          inferences: [SdmapSdk.Inference.t()],
          key: String.t() | nil,
          diagnostics: [Diagnostic.t()]
        }

  @doc """
  Runs the build. Option `cache: false` analyzes the snapshot even if the
  map cache has it, and replaces the cached entry; it also renders every
  output, even one that `SdmapCore.OutputCache` would keep. Option `progress`
  is a function that gets each `t:event/0` as the build goes; the result
  does not depend on it. Option `project`
  (see `t:SdmapCore.QueryStore.project/0`) also writes the query index of the
  map and its views into the cache, unless it is there already.
  """
  @spec run(Config.t(), Plugins.t(), keyword()) :: {:ok, report()} | {:error, [Diagnostic.t()]}
  def run(config, plugins, opts \\ []) do
    with :ok <- Plugins.check(plugins, config, [:outputs]),
         {:ok, built} <- map(config, plugins, opts) do
      use_cache = Keyword.get(opts, :cache, true) != false

      {{written, kept, output_diagnostics}, store_diagnostics} =
        outputs_and_store(config, plugins, built, use_cache, opts)

      Logger.info(
        "build finished: #{length(built.elements)} elements, #{length(built.links)} links, " <>
          "#{length(written)} outputs, #{length(kept)} of them unchanged"
      )

      {:ok,
       %{
         map: built.map,
         diagnostics: built.diagnostics ++ output_diagnostics ++ store_diagnostics,
         outputs: written,
         kept: kept
       }}
    end
  end

  @doc """
  Steps 1 to 4 of the build: the map, without rendering any output. For
  callers that need the map itself, such as a command that writes a single
  diagram; the result is the same as in `run/3`. Takes the option `cache`
  as `run/3` does, and also `cache: :only`: then the map comes only from
  the cache, and a miss is the error `no_map`; nothing is analyzed. Option
  `code` is passed on to `SdmapCore.MapCache.key/4`, `progress` as in
  `run/3`.
  """
  @spec map(Config.t(), Plugins.t(), keyword()) :: {:ok, built()} | {:error, [Diagnostic.t()]}
  def map(config, plugins, opts \\ []) do
    with :ok <- Plugins.check(plugins, config, [:analyzers, :inferencers, :dialects]),
         {:ok, manifest} <- manifest(config),
         {:ok, sources} <- snapshot_sources(config, manifest),
         {:ok, analysis, origin, cache_diagnostics} <-
           analysis(config, plugins, manifest, sources, opts) do
      %{elements: elements, links: links} = analysis
      progress(opts).({:map, :started})

      map =
        timed("map document", fn ->
          map_document(config, manifest, analysis, elements, links)
        end)

      :ok = timed("map check", fn -> check_built(map, origin, progress(opts)) end)
      put_warnings = put(config, origin, analysis)

      diagnostics =
        cache_diagnostics ++
          put_warnings ++ analysis.diagnostics ++ view_warnings(config, elements, links)

      progress(opts).(
        {:map, {:built, length(map["elements"]), length(map["links"]), diagnostics}}
      )

      {:ok,
       %{
         map: map,
         elements: elements,
         links: links,
         call_targets: analysis.call_targets,
         inferences: analysis.inferences,
         diagnostics: diagnostics,
         key: map_key(origin)
       }}
    end
  end

  defp progress(opts), do: Keyword.get(opts, :progress, fn _event -> :ok end)

  defp map_key({_cache_or_analyzed, key}), do: key
  defp map_key(:analyzed), do: nil

  # A map from the cache was checked before it was put there; only its head,
  # which comes from the configuration and the snapshot, is new.
  defp check_built(map, {:cache, _key}, progress),
    do: check_map(%{Map.delete(map, "inferences") | "elements" => [], "links" => []}, progress)

  defp check_built(map, _origin, progress), do: check_map(map, progress)

  # Only a checked map goes into the cache.
  defp put(config, {:analyzed, key}, analysis) do
    case timed("cache write", fn -> MapCache.put(config.cache_dir, key, analysis) end) do
      :ok -> []
      {:error, warning} -> [warning]
    end
  end

  defp put(_config, _origin, _analysis), do: []

  defp timed(step, fun) do
    started = System.monotonic_time(:millisecond)
    result = fun.()
    Logger.info("#{step} took #{System.monotonic_time(:millisecond) - started} ms")
    result
  end

  ## Cache

  # What the analyzers find, from the cache if it has it; otherwise analyzed.
  # Also returns where it came from (`{:cache, key}`, `{:analyzed, key}` to put it
  # into the cache once checked, or `:analyzed` without a cache) and the
  # cache's own warnings. With `cache: :only`, a miss is an error instead.
  defp analysis(config, plugins, manifest, sources, opts) do
    cond do
      Keyword.get(opts, :cache) == :only ->
        only_cached(config, plugins, manifest, opts)

      is_nil(config.cache_dir) ->
        {:ok, analyze_snapshot(config, plugins, manifest, sources, progress(opts)), :analyzed, []}

      true ->
        cached_analysis(config, plugins, manifest, sources, opts)
    end
  end

  defp only_cached(config, plugins, manifest, opts) do
    key = if config.cache_dir, do: cache_key(config, manifest, plugins, opts)

    case if(key, do: fetch_cached(config.cache_dir, key), else: {:miss, []}) do
      {{:ok, analysis}, []} ->
        {:ok, analysis, {:cache, key}, []}

      {:miss, warnings} ->
        {:error,
         warnings ++
           [
             Diagnostic.error(
               :no_map,
               "the map of this snapshot is not built yet; run sdmap build (or sdmap run) first",
               %{"dir" => config.cache_dir || ""}
             )
           ]}
    end
  end

  defp cached_analysis(config, plugins, manifest, sources, opts) do
    key = cache_key(config, manifest, plugins, opts)
    progress(opts).({:cache, :keyed})

    {fetched, warnings} =
      if Keyword.get(opts, :cache, true),
        do: fetch_cached(config.cache_dir, key),
        else: {:miss, []}

    case fetched do
      {:ok, analysis} ->
        Logger.info("map taken from the cache")
        progress(opts).({:cache, :hit})
        {:ok, analysis, {:cache, key}, warnings}

      :miss ->
        progress(opts).({:cache, :miss})
        analysis = analyze_snapshot(config, plugins, manifest, sources, progress(opts))
        {:ok, analysis, {:analyzed, key}, warnings}
    end
  end

  defp cache_key(config, manifest, plugins, opts),
    do:
      timed("cache key", fn ->
        MapCache.key(config, manifest, plugins, Keyword.take(opts, [:code]))
      end)

  defp fetch_cached(dir, key) do
    case timed("cache read", fn -> MapCache.fetch(dir, key) end) do
      {:ok, analysis} -> {{:ok, analysis}, []}
      :miss -> {:miss, []}
      {:error, warning} -> {:miss, [warning]}
    end
  end

  defp analyze_snapshot(config, plugins, manifest, sources, progress) do
    started = System.monotonic_time(:millisecond)
    read_cache = :ets.new(:sdmap_read_cache, [:set, :public, read_concurrency: true])
    read = reader(config.snapshot_dir, manifest, read_cache)
    readers = {read, file_reader(plugins, sources, read)}

    {elements, links, targets, analyzers, diagnostics} =
      try do
        analyze(config, plugins, sources, readers, progress)
      after
        :persistent_term.erase(shared_view())
        :ets.delete(read_cache)
      end

    Logger.info("analyzed the snapshot in #{System.monotonic_time(:millisecond) - started} ms")
    inferred = Infer.run(config, plugins, elements, links)

    %{
      elements: elements,
      links: links,
      call_targets: targets,
      analyzers: analyzers,
      inferencers: inferred.inferencers,
      inferences: inferred.inferences,
      diagnostics: diagnostics ++ inferred.diagnostics
    }
  end

  ## Snapshot

  defp manifest(config) do
    case Snapshot.read_manifest(config.snapshot_dir) do
      {:ok, manifest} ->
        {:ok, manifest}

      {:error, :missing} ->
        {:error,
         [
           Diagnostic.error(:missing_snapshot, "there is no snapshot yet; run acquire first", %{
             "dir" => config.snapshot_dir
           })
         ]}

      {:error, diagnostics} ->
        {:error, diagnostics}
    end
  end

  defp snapshot_sources(config, manifest) do
    entries = Map.new(manifest["sources"], &{&1["id"], &1})

    errors =
      Enum.flat_map(config.sources, fn %{source: source} ->
        case entries[source.id] do
          %{"type" => type} when type == source.type ->
            []

          nil ->
            [missing(source, "the snapshot has no entry for this source; run acquire")]

          entry ->
            [missing(source, "the snapshot entry has type #{entry["type"]}; run acquire")]
        end
      end)

    if errors == [],
      do: {:ok, Enum.map(configured_entries(config, manifest), &snapshot_source/1)},
      else: {:error, errors}
  end

  # The manifest entries of the configured sources and their parts, sorted
  # by id.
  defp configured_entries(config, manifest) do
    ids = MapSet.new(config.sources, & &1.source.id)

    manifest["sources"]
    |> Enum.filter(&MapSet.member?(ids, Snapshot.source_id(&1)))
    |> Enum.sort_by(& &1["id"])
  end

  defp missing(source, message),
    do: Diagnostic.error(:source_not_in_snapshot, message, %{"source" => source.id})

  defp snapshot_source(entry) do
    %SnapshotSource{
      id: entry["id"],
      type: entry["type"],
      mode: Config.mode(entry["mode"]),
      items:
        for i <- entry["items"] do
          %{
            key: i["key"],
            sha256: i["sha256"],
            size: i["size"],
            origin: i["origin"],
            revision: i["revision"]
          }
        end
    }
  end

  # Reads an item of the snapshot and checks its digest. Every analyzer
  # reads the artifacts it works on, so an item that was read and checked
  # is kept in `cache` for the rest of the analysis, as long as all kept
  # items stay within @read_cache_bytes; it is the same either way.
  defp reader(dir, manifest, cache) do
    items = for s <- manifest["sources"], i <- s["items"], into: %{}, do: {{s["id"], i["key"]}, i}
    :ets.insert(cache, {:bytes, 0})

    fn source_id, key ->
      case {:ets.lookup(cache, {source_id, key}), Map.fetch(items, {source_id, key})} do
        {[{_, bytes}], _} ->
          {:ok, bytes}

        {[], {:ok, item}} ->
          item
          |> then(&Snapshot.read_item(dir, &1))
          |> tap(&keep(cache, {source_id, key}, &1))

        {[], :error} ->
          {:error,
           Diagnostic.error(:unknown_item, "the snapshot has no such item", %{
             "source" => source_id,
             "item" => key
           })}
      end
    end
  end

  defp keep(cache, id, {:ok, bytes}) do
    if :ets.update_counter(cache, :bytes, byte_size(bytes)) <= @read_cache_bytes,
      do: :ets.insert(cache, {id, bytes})
  end

  defp keep(_cache, _id, _error), do: :ok

  # Opens the files of a source, given its id, as the source's connector
  # stored them (`c:SdmapSdk.Connector.file_reader/1`), or else as items.
  defp file_reader(plugins, sources, read) do
    types = Map.new(sources, &{&1.id, &1.type})

    fn source_id ->
      read_item = &read.(source_id, &1)
      connector = Map.get(plugins.connectors, types[source_id])

      if connector != nil and function_exported?(connector, :file_reader, 1),
        do: connector.file_reader(read_item),
        else: {:ok, read_item}
    end
  end

  ## Analyzers

  defp analyze(config, plugins, sources, readers, progress) do
    source_ids = MapSet.new(sources, & &1.id)
    {enabled, disabled} = Enum.split_with(config.analyzers, & &1.enabled)
    listed = Map.new(enabled, &{&1.type, &1})
    excluded = MapSet.new(disabled, & &1.type)

    # Every analyzer SDMap knows, except the excluded ones, sorted by type. An
    # analyzer that is not listed runs with no options and no pointer.
    candidates =
      for type <- plugins.analyzers |> Map.keys() |> Enum.sort(),
          not MapSet.member?(excluded, type),
          do: Map.get(listed, type, %{type: type, options: %{}, pointer: nil})

    progress.({:analyzers, length(candidates)})

    share? = match?([_, _ | _], sources)
    if share?, do: load_modules()

    initial = %{
      dialects: dialects(config, plugins),
      analyzers: Enum.map(candidates, & &1.type),
      elements: %{},
      links: [],
      diagnostics: [],
      done: MapSet.new(),
      status: Map.new(disabled, &{&1.type, :excluded}),
      progress: progress,
      share?: share?,
      view: nil
    }

    {batches, cycles} = plan(candidates, plugins)
    initial = Enum.reduce(cycles, initial, &cycle/2)
    context = {listed, plugins, sources, readers, source_ids}

    state =
      batches
      |> Enum.reduce(initial, fn
        [:matches], state -> add_matches(state)
        batch, state -> run_batch(batch, context, state)
      end)
      |> then(fn state ->
        candidates
        |> Enum.reject(&Map.has_key?(state.status, &1.type))
        |> Enum.reduce(state, &leave_out(&1, &2, listed, plugins))
      end)

    elements = state.elements |> Map.values() |> Enum.sort_by(& &1.id)

    analyzers =
      for {type, status} <- Enum.sort(state.status) do
        %{type: type, version: version(Map.fetch!(plugins.analyzers, type)), status: status}
      end

    # What each entry runs is known once every analyzer has found its links.
    links = sorted_links(state)
    targets = SdmapReach.CallTargets.find(elements, links)
    links = SdmapReach.Entries.calls(elements, links, targets)
    {elements, links, targets, analyzers, state.diagnostics}
  end

  # The steps in their order (`SdmapCore.Order`): the candidates, which are
  # sorted by type, and the `matches` links.
  # The steps of the plan in batches (see `SdmapCore.Order.batches/2`), each
  # analyzer with its configuration.
  defp plan(candidates, plugins) do
    by_type = Map.new(candidates, &{&1.type, &1})

    declared =
      Enum.map(candidates, fn analyzer ->
        module = Map.fetch!(plugins.analyzers, analyzer.type)

        %{
          type: analyzer.type,
          requires: module.requires(),
          provides: module.provides() ++ fills(module),
          reads: module.reads() ++ fills(module),
          fills: fills(module)
        }
      end)

    {steps, cycles} = Order.plan(declared)

    batches =
      for batch <- Order.batches(steps, declared),
          do: Enum.map(batch, &Map.get(by_type, &1, &1))

    {batches, cycles}
  end

  defp fills(module),
    do: if(function_exported?(module, :fills, 0), do: module.fills(), else: [])

  defp cycle({waiting, first}, state) do
    d =
      Diagnostic.warning(
        :analyzer_cycle,
        "the analyzers #{Enum.join(waiting, ", ")} read what the others provide; " <>
          "#{first} runs first",
        %{"analyzer" => first}
      )

    %{state | diagnostics: state.diagnostics ++ [d]}
  end

  # The `matches` links between the contracts found so far. Every analyzer
  # that provides contracts has run (`SdmapCore.Order`).
  defp add_matches(state) do
    {state, input} = view(state)
    %{state | links: [Matches.links(input.elements) | state.links], view: nil}
  end

  # Runs an analyzer whose requirements have run and that is listed in the
  # configuration or applies to what is found so far. Any other one is
  # left out at the end.
  # The analyzers of a batch read nothing that the others provide, so all
  # of them see the map as it is before the batch, and run at the same
  # time; their contributions are merged in the order of the plan, as if
  # they ran one after another.
  defp run_batch(batch, {listed, plugins, sources, readers, source_ids}, state) do
    {state, view} = view(state)

    ready =
      for analyzer <- batch,
          module = Map.fetch!(plugins.analyzers, analyzer.type),
          Enum.all?(module.requires(), &MapSet.member?(state.done, &1)),
          do: {analyzer, module}

    asked = for {analyzer, module} <- ready, not Map.has_key?(listed, analyzer.type), do: module
    applying = applying(asked, input(state, view, sources, readers, %{}))

    runs =
      for {analyzer, module} <- ready,
          do: {analyzer, module, Map.has_key?(listed, analyzer.type) or module in applying}

    report = state.progress

    running =
      for {analyzer, module, true} <- runs,
          do: {analyzer, module, input(state, view, sources, readers, analyzer.options)}

    results =
      running
      |> Isolated.map(&analyzer_result(&1, report))
      |> Enum.zip_with(running, fn
        {:ok, result}, {analyzer, _, _} -> {analyzer.type, result}
        {:crashed, message}, {analyzer, _, _} -> {analyzer.type, crashed(analyzer, message)}
      end)
      |> Map.new()

    Enum.reduce(runs, state, fn
      {analyzer, module, true}, state ->
        merge_result(state, analyzer, module, results[analyzer.type], source_ids)

      {analyzer, _module, false}, state ->
        %{state | status: Map.put(state.status, analyzer.type, :not_applicable)}
    end)
  end

  # What becomes of a candidate that never got to run: a listed one is
  # skipped and reported, any other one did not apply.
  defp leave_out(analyzer, state, listed, plugins) do
    if Map.has_key?(listed, analyzer.type) do
      missing =
        plugins.analyzers
        |> Map.fetch!(analyzer.type)
        |> then(& &1.requires())
        |> Enum.reject(&MapSet.member?(state.done, &1))

      skip(
        state,
        analyzer,
        "requires the analyzers #{Enum.join(missing, ", ")}, which did not run"
      )
    else
      %{state | status: Map.put(state.status, analyzer.type, :not_applicable)}
    end
  end

  # The analyzers of `modules` that apply to the input. One without the
  # optional callback applies only if listed. A crash counts as not
  # applying; the analyzer's own run would report it. One process asks them
  # all, since each process gets a copy of what was found so far; only if a
  # crash ends it, each is asked in a process of its own.
  defp applying(modules, input) do
    asked = Enum.filter(modules, &function_exported?(&1, :applies?, 1))

    case asked != [] and Isolated.run(input, &Enum.filter(asked, fn m -> applies?(m, &1) end)) do
      false -> []
      {:ok, applying} -> applying
      {:crashed, _message} -> Enum.filter(asked, &alone?(&1, input))
    end
  end

  defp alone?(module, input), do: Isolated.run(input, &applies?(module, &1)) == {:ok, true}

  defp applies?(module, input) do
    module.applies?(input) == true
  catch
    _, _ -> false
  end

  # The elements and links found so far, sorted as in a map. They are
  # sorted once after each change and kept for the steps that follow.
  # With several sources they are read from a persistent term if they fit:
  # analyzers start a process for each source, and each would copy them.
  defp view(%{view: nil} = state) do
    view = %{
      elements: state.elements |> Map.values() |> Enum.sort_by(& &1.id),
      links: sorted_links(state)
    }

    view = if state.share? and shareable?(view), do: share_view(view), else: view
    {%{state | view: view}, view}
  end

  defp view(state), do: {state, state.view}

  defp share_view(view) do
    :persistent_term.put(shared_view(), view)
    :persistent_term.get(shared_view())
  end

  # Loads the modules of the loaded applications before anything is shared.
  # A module loaded later puts its literals into the literal area next to
  # the shared view, and the VM frees the memory of an erased view only if
  # nothing else is in it.
  defp load_modules do
    modules =
      for {app, _, _} <- Application.loaded_applications(),
          module <- Application.spec(app, :modules),
          do: module

    :code.ensure_modules_loaded(modules)
  end

  # The key of the shared view, which `analyze_snapshot/5` erases.
  defp shared_view, do: {__MODULE__, :view, self()}

  defp input(state, view, sources, {read, file_reader}, options) do
    %Input{
      sources: sources,
      read: read,
      file_reader: file_reader,
      elements: view.elements,
      links: view.links,
      options: options,
      dialects: state.dialects,
      analyzers: state.analyzers
    }
  end

  # Every dialect SDMap knows, except the excluded ones, sorted by type, with
  # the options of its configuration entry, if any.
  defp dialects(config, plugins) do
    {enabled, disabled} = Enum.split_with(config.dialects, & &1.enabled)
    options = Map.new(enabled, &{&1.type, &1.options})
    excluded = MapSet.new(disabled, & &1.type)

    for {type, module} <- Enum.sort(plugins.dialects),
        not MapSet.member?(excluded, type),
        do: {module, Map.get(options, type, %{})}
  end

  defp sorted_links(state) do
    state.links
    |> Enum.reverse()
    |> List.flatten()
    |> Enum.uniq_by(&Link.sort_key/1)
    |> Enum.sort_by(&Link.sort_key/1)
  end

  # The version of the application that the plugin module belongs to.
  defp version(module) do
    with {:ok, app} <- :application.get_application(module),
         vsn when is_list(vsn) <- Application.spec(app, :vsn) do
      List.to_string(vsn)
    else
      _ -> "unknown"
    end
  end

  defp location(analyzer) do
    if analyzer.pointer,
      do: %{"analyzer" => analyzer.type, "pointer" => analyzer.pointer},
      else: %{"analyzer" => analyzer.type}
  end

  defp skip(state, analyzer, message) do
    d =
      Diagnostic.error(
        :analyzer_skipped,
        "analyzer #{analyzer.type} #{message}",
        location(analyzer)
      )

    %{
      state
      | diagnostics: state.diagnostics ++ [d],
        status: Map.put(state.status, analyzer.type, :skipped)
    }
  end

  # Runs an analyzer on its input.
  defp analyzer_result({analyzer, module, input}, report) do
    type = analyzer.type

    input = %{
      input
      | progress: fn done, total, unit ->
          report.({:analyzer, type, {:progress, done, total, unit}})
          :ok
        end,
        nested: fn name ->
          fn done, total, unit ->
            report.({:analyzer, type, {:progress, name, done, total, unit}})
            :ok
          end
        end
    }

    report.({:analyzer, type, :started})
    started = System.monotonic_time(:millisecond)
    result = call_analyzer(module, input, location(analyzer))

    Logger.info(
      "analyzer #{analyzer.type} took #{System.monotonic_time(:millisecond) - started} ms"
    )

    result
  end

  defp crashed(analyzer, message) do
    {:error,
     [
       Diagnostic.error(
         :analyzer_crashed,
         "the analyzer failed: #{message}",
         location(analyzer)
       )
     ]}
  end

  defp merge_result(state, analyzer, module, result, source_ids) do
    type = analyzer.type
    report = state.progress
    loc = location(analyzer)

    with {:ok, contribution} <- result,
         {:ok, new_elements} <- check_contribution(contribution, state.elements, source_ids, loc),
         {:ok, enriched, left_out} <- enrich(contribution.enrichments, state.elements, loc),
         :ok <-
           check_provided(contribution, module.provides() ++ fills(module), state.elements, loc) do
      found = Enum.map(contribution.diagnostics, &locate(&1, loc)) ++ left_out
      report.({:analyzer, type, {:done, found}})

      %{
        state
        | elements: state.elements |> Map.merge(enriched) |> Map.merge(new_elements),
          links: [contribution.links | state.links],
          view: nil,
          diagnostics: state.diagnostics ++ found,
          done: MapSet.put(state.done, analyzer.type),
          status: Map.put(state.status, analyzer.type, :ran)
      }
    else
      {:error, diagnostics} ->
        report.({:analyzer, type, {:failed, diagnostics}})

        %{
          state
          | diagnostics: state.diagnostics ++ diagnostics,
            status: Map.put(state.status, analyzer.type, :failed)
        }
    end
  end

  defp call_analyzer(module, input, loc) do
    case module.analyze(input) do
      {:ok, %Contribution{} = c} ->
        {:ok, c}

      {:error, %Diagnostic{} = d} ->
        {:error, [locate(d, loc)]}

      other ->
        {:error,
         [
           Diagnostic.error(
             :invalid_analyzer_result,
             "the analyzer returned #{inspect(other, limit: 3)}",
             loc
           )
         ]}
    end
  end

  defp locate(%Diagnostic{} = d, loc), do: %{d | location: Map.merge(loc, d.location)}

  # Every kind of fact in the contribution must be one the analyzer
  # provides, so that the order of the analyzers holds.
  defp check_provided(c, provides, existing, loc) do
    all = Map.merge(existing, Map.new(c.elements, &{&1.id, &1}))

    kinds =
      Enum.map(c.elements, &kind(&1.type, all[&1.id])) ++
        Enum.map(c.links, &kind(&1.type, contract_end(all, &1))) ++
        for(
          e <- c.enrichments,
          name <- Map.keys(e.attributes) ++ e.layers,
          do: existing[e.element].type <> "." <> name
        )

    missing =
      kinds
      |> Enum.uniq()
      |> Enum.reject(fn kind -> kind in provides or base_kind(kind) in provides end)
      |> Enum.sort()

    check(
      missing == [],
      "the contribution has #{Enum.join(missing, ", ")}, which the analyzer does not provide",
      loc
    )
  end

  # The kind of an element or link: its type, with the technology of its
  # contract (`requests:grpc`).
  defp kind(type, %Element{attributes: %{"contract" => %{"technology" => t}}}) when is_binary(t),
    do: type <> ":" <> t

  defp kind(type, _), do: type

  defp base_kind(kind), do: kind |> String.split(":", parts: 2) |> hd()

  defp contract_end(all, link) do
    case {all[link.to], all[link.from]} do
      {%Element{attributes: %{"contract" => _}} = to, _} -> to
      {_, from} -> from
    end
  end

  defp check_contribution(c, existing, source_ids, loc) do
    with :ok <-
           check(
             Enum.all?(c.elements, &match?(%Element{}, &1)),
             "an element is not an SdmapSdk.Element",
             loc
           ),
         :ok <-
           check(Enum.all?(c.links, &match?(%Link{}, &1)), "a link is not an SdmapSdk.Link", loc),
         :ok <-
           check(
             Enum.all?(c.diagnostics, &match?(%Diagnostic{}, &1)),
             "a diagnostic is not an SdmapSdk.Diagnostic",
             loc
           ),
         new = Map.new(c.elements, &{&1.id, &1}),
         :ok <- check(map_size(new) == length(c.elements), "two elements have the same id", loc),
         :ok <-
           check(
             Enum.all?(c.elements, &(not Map.has_key?(existing, &1.id))),
             "an element already exists",
             loc
           ),
         :ok <-
           check(
             Enum.all?(
               c.elements,
               &(&1.id == SdmapSpec.Id.element_id(&1.type, &1.source, &1.key))
             ),
             "an element id does not match its type, source and key",
             loc
           ),
         :ok <-
           check(
             Enum.all?(c.elements, &MapSet.member?(source_ids, &1.source)),
             "an element names a source that is not configured",
             loc
           ),
         all = Map.merge(existing, new),
         :ok <-
           check(
             Enum.all?(c.elements, &(is_nil(&1.parent) or Map.has_key?(all, &1.parent))),
             "an element's parent does not exist",
             loc
           ),
         :ok <-
           check(
             Enum.all?(c.links, &(Map.has_key?(all, &1.from) and Map.has_key?(all, &1.to))),
             "a link's end does not exist",
             loc
           ) do
      {:ok, new}
    end
  end

  # Applies the enrichments to the elements of earlier analyzers and returns
  # the changed elements, or an error if one of them would change what is
  # already there. Entries of `diagnostics` are only added: they are joined
  # with those the element has, without repeats and sorted. So are steps;
  # those that cross one that is there are left out, with a warning, as is
  # what contradicts the `containers` that are there. A class that one
  # analyzer calls an entity stays one (`stored_as`).
  defp enrich(enrichments, existing, loc) do
    with :ok <-
           check(
             is_list(enrichments) and Enum.all?(enrichments, &match?(%Enrichment{}, &1)),
             "an enrichment is not an SdmapSdk.Enrichment",
             loc
           ),
         :ok <-
           check(
             Enum.all?(enrichments, &Map.has_key?(existing, &1.element)),
             "an enrichment names an element that earlier analyzers did not find",
             loc
           ),
         :ok <-
           check(
             Enum.all?(
               enrichments,
               &(is_list(&1.layers) and
                   Enum.all?(&1.layers, fn l -> is_binary(l) and Regex.match?(@layer_name, l) end))
             ),
             "an enrichment has an invalid layer name",
             loc
           ),
         :ok <-
           check(
             Enum.all?(enrichments, &is_map(&1.attributes)),
             "an enrichment's attributes are not a map",
             loc
           ),
         :ok <-
           check(
             Enum.all?(
               for(e <- enrichments, key <- [@appendable, @steps], do: e.attributes[key] || []),
               &is_list/1
             ),
             "an enrichment's #{@appendable} or #{@steps} are not a list",
             loc
           ),
         :ok <-
           check(
             Enum.all?(enrichments, &is_map(Map.get(&1.attributes, @containers, %{}))),
             "an enrichment's #{@containers} are not a map",
             loc
           ),
         :ok <-
           check(
             Enum.all?(enrichments, &joinable?(&1.attributes, existing[&1.element])),
             "an enrichment's #{@joined} is not of the kind that the element has",
             loc
           ),
         set =
           for(
             e <- enrichments,
             key <- Map.keys(e.attributes),
             key not in [@appendable, @joined, @steps, @containers, @stored_as],
             do: {e.element, key}
           ),
         :ok <-
           check(
             length(Enum.uniq(set)) == length(set),
             "two enrichments set the same attribute of an element",
             loc
           ),
         :ok <-
           check(
             Enum.all?(set, fn {id, key} -> not Map.has_key?(existing[id].attributes, key) end),
             "an enrichment sets an attribute that the element already has",
             loc
           ) do
      {enriched, left_out} =
        Enum.reduce(enrichments, {%{}, []}, &apply_enrichment(&1, &2, existing))

      {:ok, enriched, Enum.map(left_out, &left_out(&1, loc))}
    end
  end

  defp left_out({element, name}, loc) when is_binary(name) do
    Diagnostic.warning(
      :conflicting_container,
      "what #{name} holds was left out: an analyzer before says something else",
      Map.merge(loc, %{"source" => element.source, "element" => element.id})
    )
  end

  defp left_out({element, step}, loc) do
    Diagnostic.warning(
      :crossing_step,
      "a #{step["kind"]} step of layer #{step["layer"]} was left out: " <>
        "it shares only some nodes with a step that is there",
      Map.merge(loc, %{"source" => element.source, "element" => element.id})
    )
  end

  defp joinable?(%{@joined => %{"kind" => kind}}, element),
    do: match?(%{"kind" => ^kind}, Map.get(element.attributes, @joined, %{"kind" => kind}))

  defp joinable?(attributes, _element), do: not Map.has_key?(attributes, @joined)

  defp apply_enrichment(enrichment, {acc, left_out}, existing) do
    element = Map.get(acc, enrichment.element, existing[enrichment.element])
    {new, attributes} = Map.pop(enrichment.attributes, @steps, [])
    {steps, crossing} = Steps.join(Map.get(element.attributes, @steps, []), new)

    {_, conflicts} =
      Containers.join(
        Map.get(element.attributes, @containers, %{}),
        Map.get(attributes, @containers, %{})
      )

    attributes =
      Map.merge(element.attributes, attributes, fn
        @appendable, old, new -> Ui.diagnostics(old ++ new)
        @joined, old, new -> Graph.join([old, new])
        @containers, old, new -> old |> Containers.join(new) |> elem(0)
        @stored_as, old, new -> if "entity" in [old, new], do: "entity", else: old
      end)

    enriched = %{
      element
      | layers: (element.layers ++ enrichment.layers) |> Enum.sort() |> Enum.dedup(),
        attributes: if(steps == [], do: attributes, else: Map.put(attributes, @steps, steps))
    }

    {Map.put(acc, element.id, enriched),
     left_out ++ Enum.map(crossing ++ conflicts, &{element, &1})}
  end

  defp check(true, _message, _loc), do: :ok

  defp check(false, message, loc),
    do:
      {:error,
       [
         Diagnostic.error(
           :invalid_contribution,
           "the analyzer's result was left out: #{message}",
           loc
         )
       ]}

  ## Map

  defp map_document(config, manifest, analysis, elements, links) do
    config
    |> head(manifest)
    |> Map.merge(%{
      "analyzers" => Enum.map(analysis.analyzers, &status_json/1),
      "elements" => Enum.map(elements, &Element.to_json/1),
      "links" => Enum.map(links, &Link.to_json/1)
    })
    |> Map.merge(estimates(config, analysis))
  end

  # Estimates only where inferencers are listed, so that a map without
  # them is the same as one built before inference existed.
  defp estimates(%Config{inferencers: []}, _analysis), do: %{}

  defp estimates(_config, analysis) do
    %{
      "inferencers" => Enum.map(analysis.inferencers, &status_json/1),
      "inferences" => Enum.map(analysis.inferences, &SdmapSdk.Inference.to_json/1)
    }
  end

  defp status_json(entry),
    do: %{
      "type" => entry.type,
      "version" => entry.version,
      "status" => Atom.to_string(entry.status)
    }

  @doc """
  The part of the map document that comes from the configuration and the
  snapshot manifest alone: `spec_version`, `name` and `sources`. It can
  change while the analysis (and so the map cache key) stays the same, for
  example when a source is acquired again without changes.
  """
  @spec head(Config.t(), map()) :: map()
  def head(config, manifest) do
    %{
      "spec_version" => SdmapSpec.version(),
      "name" => config.name,
      "sources" =>
        for entry <- configured_entries(config, manifest) do
          %{
            "id" => entry["id"],
            "type" => entry["type"],
            "mode" => entry["mode"],
            "snapshot" => SdmapSpec.Id.value_id(entry)
          }
        end
    }
  end

  # The steps above guarantee a valid map; a failure here is a bug.
  defp check_map(map, progress) do
    case validate_map(map, progress) do
      :ok ->
        :ok

      {:error, errors} ->
        raise "internal error: the map violates the specification: #{inspect(Enum.take(errors, 5))}"
    end
  end

  # `SdmapSpec.validate(:map, map)`, one element and link at a time so that
  # it can report its progress: the map without them against the schema,
  # each of them against the schema of its array's items, then the rules.
  defp validate_map(map, progress) do
    schema = SdmapSpec.schema(:map)

    items =
      for key <- ["elements", "links"],
          item_schema = Map.put(schema["properties"][key]["items"], "$defs", schema["$defs"]),
          {item, index} <- Enum.with_index(map[key]),
          do: {"/#{key}/#{index}", item_schema, item}

    total = length(items)
    if total > 0, do: progress.({:map, {:checking, 0, total}})

    # In about a hundred chunks, checked on all schedulers and reported in
    # order as each is done.
    item_errors =
      items
      |> Enum.chunk_every(max(div(total + 99, 100), 1))
      |> Task.async_stream(
        fn chunk ->
          {length(chunk),
           Enum.flat_map(chunk, fn {pointer, item_schema, item} ->
             schema_errors(item_schema, item, pointer)
           end)}
        end,
        ordered: true,
        timeout: :infinity
      )
      |> Enum.map_reduce(0, fn {:ok, {n, errors}}, done ->
        progress.({:map, {:checking, done + n, total}})
        {errors, done + n}
      end)
      |> elem(0)
      |> Enum.concat()

    errors = schema_errors(schema, %{map | "elements" => [], "links" => []}, "") ++ item_errors

    case errors do
      [] -> SdmapSpec.Rules.check(:map, map)
      errors -> {:error, errors |> Enum.uniq() |> Enum.sort()}
    end
  end

  defp schema_errors(schema, value, pointer) do
    case SdmapSpec.Schema.validate(schema, value) do
      :ok -> []
      {:error, errors} -> for {path, message} <- errors, do: {pointer <> path, message}
    end
  end

  ## Outputs

  # The outputs and the query index read the map at the same time, if it
  # can be shared as a persistent term, so that no task copies it; a larger
  # map is read by one after another in this process.
  defp outputs_and_store(config, plugins, built, use_cache, opts) do
    if shareable?(built) do
      shared = {__MODULE__, make_ref()}
      :persistent_term.put(shared, built)

      try do
        store = Task.async(fn -> put_store(config, :persistent_term.get(shared), opts) end)
        outputs = render_outputs(config, plugins, {:shared, shared}, use_cache, progress(opts))
        put_view_names(config, built)
        {outputs, Task.await(store, :infinity)}
      after
        :persistent_term.erase(shared)
      end
    else
      outputs = render_outputs(config, plugins, {:own, built}, use_cache, progress(opts))
      put_view_names(config, built)
      {outputs, put_store(config, built, opts)}
    end
  end

  # Whether `term` fits as a persistent term into the VM's literal area
  # (whose size the release sets), leaving room for what is shared while
  # it is; a term that does not fit would abort the VM.
  defp shareable?(term) do
    sizes = literal_area()
    bytes = :erts_debug.flat_size(term) * :erlang.system_info(:wordsize)
    bytes <= div(sizes[:total] - sizes[:used], 2)
  end

  defp literal_area do
    with {:literal_mmap, literal} <-
           List.keyfind(:erlang.system_info({:allocator, :erts_mmap}), :literal_mmap, 0),
         {:supercarrier, carrier} <- List.keyfind(literal, :supercarrier, 0),
         {:sizes, sizes} <- List.keyfind(carrier, :sizes, 0) do
      sizes
    else
      _ -> [total: 0, used: 0]
    end
  end

  # Each output is rendered and written, unless the output cache finds it
  # unchanged; then its directory stays as it is. With a shared map the
  # outputs render at the same time, else in turn; they are written one
  # after another in the configured order, so directories are replaced as
  # if they rendered in turn.
  defp render_outputs(config, plugins, shared, use_cache, progress) do
    progress.({:outputs, length(config.outputs)})

    prepare = &prepare_output(&1, config, plugins, shared, use_cache, progress)

    results =
      case shared do
        {:shared, _} ->
          config.outputs
          |> Task.async_stream(prepare, ordered: true, timeout: :infinity)
          |> Enum.map(fn {:ok, prepared} -> prepared end)

        {:own, _} ->
          Enum.map(config.outputs, prepare)
      end
      |> Enum.map(fn {output, prepared} ->
        result = finish_output(prepared, config, output, progress)
        progress.({:output, output.dir, output_status(result)})
        result
      end)

    {for({status, dir} <- results, status in [:ok, :kept], do: dir),
     for({:kept, dir} <- results, do: dir), for({:error, ds} <- results, d <- ds, do: d)}
  end

  defp prepare_output(output, config, plugins, shared, use_cache, progress) do
    built =
      case shared do
        {:shared, key} -> :persistent_term.get(key)
        {:own, built} -> built
      end

    module = Map.fetch!(plugins.outputs, output.type)
    loc = %{"output" => output.type, "pointer" => output.pointer}
    key = output_key(config, output, built, module)
    progress.({:output, output.dir, :started})

    prepared =
      if use_cache and key != nil and
           OutputCache.fresh?(config.cache_dir, output.pointer, key, output.dir) do
        Logger.info("output #{output.type} unchanged, kept #{output.dir}")
        {:kept, output.dir}
      else
        render_output(config, output, module, built, key, loc, progress)
      end

    {output, prepared}
  end

  # The query index, if the caller says how views project the map.
  defp put_store(config, built, opts) do
    case Keyword.fetch(opts, :project) do
      {:ok, project} -> timed("query index", fn -> write_store(config, built, project) end)
      :error -> []
    end
  end

  defp write_store(config, built, project) do
    case QueryStore.put(config, built, project) do
      :ok -> []
      {:error, warning} -> [warning]
    end
  end

  # The names of the views, for the shell completion of --view.
  defp put_view_names(%Config{cache_dir: nil}, _built), do: :ok

  defp put_view_names(config, built) do
    views = views(config.views, built.elements, built.links)
    ViewNames.put(config.cache_dir, Enum.map(views, & &1.name))
  end

  defp output_status({:ok, _dir}), do: :written
  defp output_status({:kept, _dir}), do: :kept
  defp output_status({:error, _diagnostics}), do: :failed

  defp output_key(%Config{cache_dir: nil}, _output, _built, _module), do: nil
  defp output_key(_config, _output, %{key: nil}, _module), do: nil

  defp output_key(config, output, built, module),
    do: OutputCache.key(config, output, built.key, built.map, module)

  defp render_output(config, output, module, built, key, loc, progress) do
    if key, do: OutputCache.delete(config.cache_dir, output.pointer)

    input = %{output_input(config, built) | progress: output_report(output, progress)}

    with {:ok, files} <- call_output(module, input, output.options, loc),
         do: {:rendered, files, key, loc}
  end

  defp finish_output({:rendered, files, key, loc}, config, output, progress) do
    with :ok <- Writer.write(output.dir, files, loc, output_report(output, progress)) do
      if key, do: OutputCache.put(config.cache_dir, output.pointer, key, OutputCache.files(files))
      {:ok, output.dir}
    end
  end

  defp finish_output(result, _config, _output, _progress), do: result

  defp output_report(output, progress) do
    fn done, total, unit ->
      progress.({:output, output.dir, {:progress, done, total, unit}})
      :ok
    end
  end

  defp output_input(config, built) do
    %{map: map} = built

    %SdmapSdk.Output.Input{
      name: config.name,
      sources:
        for s <- map["sources"] do
          %{
            id: s["id"],
            type: s["type"],
            mode: Config.mode(s["mode"]),
            snapshot: s["snapshot"]
          }
        end,
      analyzers:
        for a <- map["analyzers"] do
          %{type: a["type"], version: a["version"], status: status(a["status"])}
        end,
      elements: built.elements,
      links: built.links,
      call_targets: built.call_targets,
      inferencers:
        if map["inferencers"] do
          for i <- map["inferencers"] do
            %{type: i["type"], version: i["version"], status: status(i["status"])}
          end
        end,
      inferences: built.inferences,
      views: views(config.views, built.elements, built.links)
    }
  end

  defp status("ran"), do: :ran
  defp status("failed"), do: :failed
  defp status("skipped"), do: :skipped
  defp status("excluded"), do: :excluded
  defp status("not_applicable"), do: :not_applicable

  @doc """
  The views an output offers, with their layers and abstractions resolved,
  for the elements and links it gets.

  `configured` are the configuration's views, or `nil` for the default
  views: `augmented` (all layers and all abstractions), if the elements
  have abstractions, then `code` (all layers, no abstractions). The
  abstractions are the layers of the elements that represent others (the
  `from` of a `represents` link). A view without `layers` selects all
  layers of `elements`, sorted; `abstractions: :all` selects all
  abstractions, sorted.
  """
  @spec views([Config.view()] | nil, [Element.t()], [Link.t()]) :: [SdmapSdk.Output.Input.view()]
  def views(configured, elements, links) do
    all = elements |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()
    abstractions = abstractions(elements, links)

    for v <- configured || default_views(abstractions) do
      %{
        name: v.name,
        layers: v.layers || all,
        abstractions: if(v.abstractions == :all, do: abstractions, else: v.abstractions)
      }
    end
  end

  # The layers of representing elements, sorted.
  defp abstractions(elements, links) do
    representing =
      for %Link{type: "represents", from: from} <- links, into: MapSet.new(), do: from

    elements
    |> Enum.filter(&MapSet.member?(representing, &1.id))
    |> Enum.flat_map(& &1.layers)
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp default_views([]), do: [%{name: "code", layers: nil, abstractions: []}]

  defp default_views(_abstractions) do
    [
      %{name: "augmented", layers: nil, abstractions: :all},
      %{name: "code", layers: nil, abstractions: []}
    ]
  end

  # A configured view whose layers no element has, or that names an
  # abstraction no representing element has, is offered all the same; say so.
  defp view_warnings(%Config{views: nil}, _elements, _links), do: []

  defp view_warnings(%Config{views: views}, elements, links) do
    present = elements |> Enum.flat_map(& &1.layers) |> MapSet.new()
    abstractions = elements |> abstractions(links) |> MapSet.new()

    empty =
      for %{layers: [_ | _] = layers} = v <- views,
          not Enum.any?(layers, &MapSet.member?(present, &1)) do
        Diagnostic.warning(
          :empty_view,
          "no element of the map has a layer of view #{v.name}: #{Enum.join(layers, ", ")}",
          %{"pointer" => v.pointer <> "/layers"}
        )
      end

    unknown =
      for %{abstractions: [_ | _] = names} = v <- views,
          missing = Enum.reject(names, &MapSet.member?(abstractions, &1)),
          missing != [] do
        Diagnostic.warning(
          :unknown_abstraction,
          "no representing element of the map has a layer of view #{v.name}: " <>
            Enum.join(missing, ", "),
          %{"pointer" => v.pointer <> "/abstractions"}
        )
      end

    empty ++ unknown
  end

  defp call_output(module, input, options, loc) do
    case Isolated.run(input, &module.render(&1, options)) do
      {:ok, {:ok, files}} when is_list(files) ->
        {:ok, files}

      {:ok, {:error, %Diagnostic{} = d}} ->
        {:error, [locate(d, loc)]}

      {:crashed, message} ->
        {:error, [Diagnostic.error(:output_crashed, "the output failed: #{message}", loc)]}

      {:ok, other} ->
        {:error,
         [
           Diagnostic.error(
             :invalid_output_result,
             "the output returned #{inspect(other, limit: 3)}",
             loc
           )
         ]}
    end
  end
end
