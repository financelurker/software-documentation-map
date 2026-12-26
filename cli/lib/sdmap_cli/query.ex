# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Query do
  @moduledoc """
  `sdmap query`: answers small questions about the built map (see
  `SdmapCore.Query`) without building it.

      sdmap query find TERM [--type T]... [--limit N]
      sdmap query show ELEMENT
      sdmap query links ELEMENT [--direction in|out|both] [--type LINK]... [--depth N] [--limit N]
      sdmap query entries [--type T]... [--technology T]... [--exported] [--limit N]
      sdmap query chain ELEMENT [--depth N] [--limit N]
      sdmap query impact ELEMENT [--limit N] [--color auto|always|never]
      sdmap query path FROM TO [--depth N] [--limit N] [--color auto|always|never]
      sdmap query views
      sdmap query similar ELEMENT [--limit N]
      sdmap query family ELEMENT [--limit N]
      sdmap query complete WORD [--limit N]

  and for all of them `[--format text|json] [--config FILE]`, and but for
  `views`, `similar` and `family` `[--view NAME]`.

  `similar` lists the data structures that hold the same data as ELEMENT
  (a class, a table or a message): first those the facts of the map join
  to it (`maps`, `copies` and `represents` links, marked `proven`), then
  the estimates of the map's inferencers (`inferences` of kind `similar`,
  see the `similarity` inferencer), the highest value first, shown as
  `~ 0.83`. A value is how well the fields of the two structures match,
  not a probability. It looks at the whole map, not a view.

  `family` lists the families of data structures that hold ELEMENT
  (`inferences` of kind `family`), the highest value first: each with its
  structures and its meanings, the fields that hold one meaning in each
  structure (`-` where a structure has none), as a matrix.

  `impact` shows what an element (a method, a contract, or a class, bean
  or data type for its methods or operations) sets off and what sets it
  off, as two flat lists over the whole map, without a depth: the
  `upstream triggers`, the entries of the map from which it can be
  reached, and the `downstream effects`, every contract it reads, writes,
  requests and sends to, directly or further on; for a class, a data
  type or a table also the `information`: the interactions that carry
  its data and the parts of the user interface that present it. `path` shows what lies
  between two elements, such as a trigger and an effect of `impact`: the
  effects on the way, the decisions that must hold, and the side exits.
  Both read the whole map, in any view; the view names the methods only.
  Their text has ANSI colors on a terminal that takes them (`--color
  auto`, the default; see `SdmapCli.Help.terminal/1`), or with `--color
  always`; never with `--color never`. See `SdmapCli.Query.Impact` for
  their output.

  `complete` is for the Bash completion (`cli/shell/sdmap-completion.sh`):
  the names and keys of the elements in the view that start with WORD,
  ignoring case, one per line as they are, so that the shell can insert
  them (see `SdmapCore.Query.complete/3`). If there are more than `--limit`,
  a last line `# N results, showing M; common prefix:` gives, after a tab,
  the prefix they all share.

  `views` lists the views of the map, the default first: their names,
  layers and abstractions.

  `--view` names a view of the map, as in the web map; without it, the
  first view (`augmented` if the map has abstractions). A query sees the
  map as `SdmapCli.View` describes: projected onto the view, and of the code
  only the public and protected types and members.

  The map comes only from the map cache, which `sdmap build` and `sdmap run`
  fill; without it, the query fails at once with `no_map` (exit code 2)
  instead of analyzing, which can take minutes.

  `text` (the default) prints one line per element, with tab-separated
  columns, and a last line starting with `#` if the list was cut. Text
  from the map comes from the analyzed code: control characters in it are
  written as `\\u{…}` escapes and long values are cut, so that it cannot
  change the terminal or the line format. `json` prints one canonical JSON
  document, `{"format": "sdmap-query/1", "map", "sources", "query",
  "results", "total", "truncated"}`, with elements in the form of the map
  schema.
  """

  alias SdmapCli.Query.Impact, as: ImpactOutput
  alias SdmapCore.Query
  alias SdmapCore.Query.{Aspects, Dispatched, Flow, Index}
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson

  @format "sdmap-query/1"
  @commands ~w(find show links entries chain impact path aspects views similar family complete)
  @max_limit 1000
  @max_depth 5
  @max_chain_depth 20
  @chain_depth 8
  @max_text 200

  # The queries of estimates, which read the map cache.
  @estimates ["similar", "family"]

  @doc "The subcommands of `sdmap query`, in the order of the usage text."
  @spec commands() :: [String.t()]
  def commands, do: @commands

  @doc "The options of `sdmap query`."
  @spec options() :: keyword()
  def options,
    do: [
      config: :string,
      format: :string,
      limit: :integer,
      type: [:string, :keep],
      technology: [:string, :keep],
      exported: :boolean,
      direction: :string,
      depth: :integer,
      view: :string,
      color: :string,
      details: :boolean
    ]

  @doc """
  Checks the parsed arguments of `sdmap query`: the subcommand, its one
  argument (if it takes one) and the options it allows. Returns the query.
  """
  @spec check(keyword(), [String.t()]) :: {:ok, map()} | {:error, String.t()}
  def check(opts, args) do
    with {:ok, command, arg} <- command(args),
         :ok <- allowed(command, opts),
         {:ok, format} <- one_of(Keyword.get(opts, :format, "text"), ~w(text json), "--format"),
         {:ok, direction} <-
           one_of(Keyword.get(opts, :direction, "out"), ~w(in out both), "--direction"),
         {:ok, color} <-
           one_of(Keyword.get(opts, :color, "auto"), ~w(auto always never), "--color"),
         :ok <- in_range(Keyword.get(opts, :limit, 50), @max_limit, "--limit"),
         :ok <- in_range(Keyword.get(opts, :depth, 1), max_depth(command), "--depth") do
      {:ok,
       %{
         command: command,
         arg: arg,
         format: format,
         direction: String.to_existing_atom(direction),
         limit: Keyword.get(opts, :limit, 50),
         depth: Keyword.get(opts, :depth, default_depth(command)),
         types: opts |> Keyword.get_values(:type) |> Enum.sort() |> Enum.uniq(),
         technologies: opts |> Keyword.get_values(:technology) |> Enum.sort() |> Enum.uniq(),
         exported: Keyword.get(opts, :exported, false),
         view: opts[:view],
         color: color,
         details: Keyword.get(opts, :details, false),
         config: Keyword.get(opts, :config, "sdmap.json")
       }}
    end
  end

  @doc """
  Resolves `--color auto` of `impact` and `path` for the terminal of
  standard output (see `SdmapCli.Help.terminal/1`): returns the arguments
  with the answer added as `--color always|never`, for the map server,
  and the query with it. Other queries are returned as they are.
  """
  @spec with_color([String.t()], map()) :: {[String.t()], map()}
  def with_color(args, %{command: c, color: "auto"} = query) when c in ["impact", "path"] do
    color = if SdmapCli.Help.terminal(:stdio).color, do: "always", else: "never"
    {args ++ ["--color", color], %{query | color: color}}
  end

  def with_color(args, query), do: {args, query}

  @deep ["chain", "path"]

  defp max_depth(c) when c in @deep, do: @max_chain_depth
  defp max_depth(_command), do: @max_depth

  defp default_depth(c) when c in @deep, do: @chain_depth
  defp default_depth(_command), do: 1

  @with_element ["find", "show", "links", "chain", "impact", "aspects", "similar", "family"]

  defp command([c, arg]) when c in @with_element, do: {:ok, c, arg}
  defp command(["path", from, to]), do: {:ok, "path", [from, to]}
  defp command(["path" | _]), do: {:error, "query path needs exactly two elements: FROM TO"}
  defp command([c]) when c in ["entries", "views"], do: {:ok, c, nil}
  defp command(["complete", word]), do: {:ok, "complete", word}
  defp command(["complete" | _]), do: {:error, "query complete needs exactly one WORD"}

  defp command([c | _]) when c in @with_element,
    do: {:error, "query #{c} needs exactly one #{if c == "find", do: "TERM", else: "ELEMENT"}"}

  defp command([c | _]) when c in ["entries", "views"],
    do: {:error, "query #{c} takes no arguments"}

  defp command(_), do: {:error, "query needs one of: #{Enum.join(@commands, ", ")}"}

  @only %{
    "show" => [:limit, :type, :direction, :depth, :technology, :exported, :color, :details],
    "find" => [:direction, :depth, :technology, :exported, :color, :details],
    "entries" => [:direction, :depth, :color, :details],
    "links" => [:technology, :exported, :color, :details],
    "chain" => [:type, :direction, :technology, :exported, :color, :details],
    "impact" => [:type, :direction, :depth, :technology, :exported],
    "path" => [:type, :direction, :technology, :exported, :details],
    "aspects" => [:type, :direction, :depth, :technology, :exported, :color, :details],
    "views" => [
      :limit,
      :type,
      :direction,
      :depth,
      :technology,
      :exported,
      :view,
      :color,
      :details
    ],
    "similar" => [:type, :direction, :depth, :technology, :exported, :view, :color, :details],
    "family" => [:type, :direction, :depth, :technology, :exported, :view, :color, :details],
    "complete" => [:type, :direction, :depth, :technology, :exported, :color, :details]
  }

  defp allowed(command, opts) do
    case Enum.find(@only[command], &Keyword.has_key?(opts, &1)) do
      nil ->
        :ok

      option ->
        {:error,
         "query #{command} has no option --#{String.replace(to_string(option), "_", "-")}"}
    end
  end

  defp one_of(value, allowed, option) do
    if value in allowed,
      do: {:ok, value},
      else: {:error, "#{option} must be one of #{Enum.join(allowed, ", ")}"}
  end

  defp in_range(value, max, option) do
    if value in 1..max, do: :ok, else: {:error, "#{option} must be from 1 to #{max}"}
  end

  @typedoc """
  Where a query gets its map from: given the configuration path and the
  `--view` option (or `nil`), the head of the map document (name,
  sources), the view, all views of the map, the elements and links in that view
  (either the lists, or an index as `elements` with `links` empty), the
  whole map in the same form with the function that gives the element
  showing an element in the view (for `chain` in a view with
  abstractions), whether the map is stale, and a function to call when the query is
  done; or why there is none.
  """
  @type source ::
          (Path.t(), String.t() | nil ->
             {:ok,
              %{
                map: map(),
                view: SdmapCli.View.t(),
                views: [SdmapCli.View.t()],
                elements: SdmapCore.Query.map_data(),
                links: [SdmapSdk.Link.t()],
                whole: %{
                  elements: SdmapCore.Query.map_data(),
                  links: [SdmapSdk.Link.t()],
                  owner: (String.t() -> SdmapSdk.Element.t() | nil)
                },
                stale: boolean(),
                done: (-> :ok)
              }}
             | {:error, [SdmapSdk.Diagnostic.t()] | String.t()})

  @doc """
  Runs a checked query on the map of the configuration, from the cache.
  Writes the answer to standard output and problems to standard error;
  returns the exit code.
  """
  @spec run(map(), [module()], (SdmapSdk.Diagnostic.t() -> :ok)) :: non_neg_integer()
  def run(%{command: command} = query, plugins, _print) when command in @estimates do
    # The query index keeps no estimates: these read the map cache.
    {code, out, err} = execute(query, direct(plugins))
    IO.write(out)
    IO.write(:stderr, err)
    code
  end

  def run(query, plugins, _print) do
    {code, out, err} =
      SdmapCli.Store.answer(query.config, plugins, &execute(query, stored(&1)), fn ->
        execute(query, direct(plugins))
      end)

    IO.write(out)
    IO.write(:stderr, err)
    code
  end

  @doc """
  The map from the query index in the cache (see `SdmapCore.QueryStore`),
  which `sdmap build` writes: each question reads only the rows it needs.
  """
  @spec stored(SdmapCore.QueryStore.t()) :: source()
  def stored(store) do
    fn _path, view_name ->
      with {:ok, view} <- SdmapCli.View.select(Enum.map(store.views, & &1.view), view_name) do
        %{index: index} = Enum.find(store.views, &(&1.view == view))

        {:ok,
         %{
           map: store.map,
           view: view,
           views: Enum.map(store.views, & &1.view),
           elements: index,
           links: [],
           whole: %{
             elements: store.index,
             links: [],
             owner: &Index.element(index, Index.shadow(index, &1))
           },
           stale: false,
           done: fn -> :ok end
         }}
      end
    end
  end

  @doc """
  The map from the cache, read for this one query and projected onto the
  one view. Building an index would cost more than one query over the
  lists saves.
  """
  @spec direct([module()]) :: source()
  def direct(plugins) do
    fn config_path, view_name ->
      with {:ok, config, built} <- SdmapCore.build_map(config_path, plugins, cache: :only),
           views = SdmapCore.Build.views(config.views, built.elements, built.links),
           {:ok, view} <- SdmapCli.View.select(views, view_name) do
        # With what the dispatched calls reach, as the query index has it.
        marked = Dispatched.mark(built.links, built.call_targets)

        {elements, links, shadows} =
          SdmapCli.View.project_with_shadows(built.elements, marked, view)

        by_id = Map.new(elements, &{&1.id, &1})

        {:ok,
         %{
           map: built.map,
           view: view,
           views: views,
           elements: elements,
           links: links,
           whole: %{
             elements: built.elements,
             links: marked,
             owner: &Map.get(by_id, Map.get(shadows, &1, &1))
           },
           inferencers: built.map["inferencers"],
           inferences: built.inferences,
           stale: false,
           done: fn -> :ok end
         }}
      end
    end
  end

  @doc """
  Runs a checked query with the map from `source`. Returns the exit code,
  what goes to standard output and what goes to standard error. A stale
  map (see `SdmapCore.MapServer`) is still used; standard error says so, and
  the JSON answer has `"stale": true`.
  """
  @spec execute(map(), source()) :: {non_neg_integer(), iodata(), iodata()}
  def execute(query, source) do
    case source.(query.config, query.view) do
      {:ok, found} ->
        try do
          answer_with(query, found)
        after
          found.done.()
        end

      {:error, diagnostics} when is_list(diagnostics) ->
        {2, [], Enum.map(diagnostics, &[SdmapCli.format(&1), "\n"])}

      {:error, message} when is_binary(message) ->
        {2, [], ["error: ", message, "\n"]}
    end
  end

  defp answer_with(query, found) do
    # Asked for a view without abstractions, entries list the API of code too;
    # without --view, a map without abstractions (a library) keeps the
    # fallback and its note.
    code = query.view != nil and found.view.abstractions == []
    query = Map.merge(query, %{view: found.view.name, code: code})

    case respond(query, found) do
      {:ok, results, total} ->
        {0, render(query.format, query, found.map, results, total, found.stale),
         stale_warning(found.stale)}

      {:ok, results, total, note} ->
        {0, render(query.format, query, found.map, results, total, found.stale),
         [stale_warning(found.stale), note]}

      {:error, {:no_start, element}} ->
        {2, [],
         "error: query #{query.command} cannot start from #{text(element.key)}, a " <>
           "#{element.type}; name a method, a contract (such as an endpoint, a channel or " <>
           "a table), a class, a bean or a data type [unsupported_start]\n"}

      {:error, {:not_found, ref}} ->
        {2, [], "error: no element #{text(ref)} in the map [unknown_element]\n"}

      {:error, {:ambiguous, ref, candidates}} ->
        {2, [],
         "error: #{text(ref)} names several elements; use TYPE:NAME, TYPE:KEY or an id [ambiguous_element]\n" <>
           Enum.map_join(candidates, "", &("  " <> element_line(&1) <> "\n"))}
    end
  end

  @doc "The warning for an answer from a stale map, or nothing."
  @spec stale_warning(boolean()) :: iodata()
  def stale_warning(false), do: []

  def stale_warning(true),
    do:
      "warning: the map server answered from the map it loaded; the configuration or " <>
        "the snapshot changed since, and the new map is not loaded yet (run sdmap build " <>
        "if it is not built) [stale_map]\n"

  # In a view with abstractions, the chain goes from contract to contract
  # through the whole map, since the methods that hold the control flow are
  # shadowed in the view.
  defp respond(%{command: "chain"} = q, %{view: %{abstractions: [_ | _]}} = found) do
    whole = found.whole
    opts = [depth: q.depth, limit: q.limit, abstract: whole.owner]

    with {:ok, _start, page} <- Query.chain(whole.elements, whole.links, q.arg, opts),
         do: {:ok, page.items, page.total}
  end

  # Impact and path read the whole map, in any view: the methods that hold
  # the control flow may be shadowed or left out of the view. The view
  # names the methods only.
  defp respond(%{command: "impact"} = q, found) do
    whole = found.whole

    with {:ok, result} <- Query.impact(whole.elements, whole.links, q.arg, []) do
      result =
        Map.merge(result, %{
          label: labeler(found),
          limit: q.limit,
          color: color?(q),
          details: q.details,
          lookup: lookup(found)
        })

      {:ok, [result], 1}
    end
  end

  # Cross-cutting behaviour comes from the whole map too: what intercepts
  # a place may be linked to a package or a component the view leaves out.
  defp respond(%{command: "aspects"} = q, found) do
    whole = found.whole

    with {:ok, result} <- Query.aspects(whole.elements, whole.links, q.arg, limit: q.limit) do
      {:ok, [result], 1}
    end
  end

  defp respond(%{command: "path", arg: [from, to]} = q, found) do
    whole = found.whole

    with {:ok, result} <- Query.path(whole.elements, whole.links, from, to, depth: q.depth) do
      result =
        Map.merge(result, %{
          label: labeler(found),
          limit: q.limit,
          depth: q.depth,
          color: color?(q)
        })

      {:ok, [result], 1, no_path_note(result, from, to)}
    end
  end

  defp respond(%{command: "views"}, found), do: {:ok, found.views, length(found.views)}

  # One result: the references, how many there are and their common
  # prefix (see SdmapCore.Query.complete/3).
  defp respond(%{command: "complete"} = q, found),
    do: {:ok, [Query.complete(found.elements, q.arg, q.limit)], 1}

  defp respond(%{command: "similar"} = q, found), do: similar(q, found)
  defp respond(%{command: "family"} = q, found), do: family(q, found)
  defp respond(q, found), do: answer(q, found.elements, found.links)

  defp answer(%{command: "find"} = q, elements, _links) do
    page = Query.find(elements, q.arg, q.types, q.limit)
    {:ok, page.items, page.total}
  end

  defp answer(%{command: "show"} = q, elements, links) do
    with {:ok, detail} <- Query.show(elements, links, q.arg), do: {:ok, [detail], 1}
  end

  defp answer(%{command: "links"} = q, elements, links) do
    opts = [direction: q.direction, types: q.types, depth: q.depth, limit: q.limit]

    with {:ok, _start, page} <- Query.links(elements, links, q.arg, opts),
         do: {:ok, page.items, page.total}
  end

  defp answer(%{command: "entries"} = q, elements, links) do
    page =
      Query.entries(elements, links, q.types, q.limit,
        technologies: q.technologies,
        exported: q.exported,
        all: Map.get(q, :code, false)
      )

    {:ok, page.items, page.total, fallback_note(page.fallback)}
  end

  defp answer(%{command: "chain"} = q, elements, links) do
    with {:ok, _start, page} <-
           Query.chain(elements, links, q.arg, depth: q.depth, limit: q.limit),
         do: {:ok, page.items, page.total}
  end

  # `--color auto` is resolved by the client (`with_color/2`), so that a
  # map server, which has no terminal, paints only what the client asked.
  defp color?(q), do: q.color == "always"

  defp no_path_note(%{paths: [_ | _]}, _from, _to), do: []

  defp no_path_note(result, from, to) do
    reverse =
      if result.reverse,
        do: "; there is one the other way (sdmap query path #{quote_arg(to)} #{quote_arg(from)})",
        else: ""

    "note: no path from #{text(from)} to #{text(to)} within --depth #{result.depth}#{reverse} [no_path]\n"
  end

  defp quote_arg(arg) do
    if String.match?(arg, ~r/^[A-Za-z0-9_.:#\/{}$<>;\[-]+$/),
      do: text(arg),
      else: "\"" <> text(arg) <> "\""
  end

  # Names a method by the element that shows it in the view (a bean) or
  # its class, and its name without parameters: `OrderService.place`.
  # The element of an id in the whole map, or nil.
  defp lookup(found) do
    case found.whole.elements do
      %Index{} = index ->
        &Index.element(index, &1)

      list ->
        by_id = Map.new(list, &{&1.id, &1})
        &Map.get(by_id, &1)
    end
  end

  defp labeler(found) do
    whole = found.whole
    element = lookup(found)

    fn method ->
      owner = whole.owner.(method.id)

      base =
        cond do
          owner != nil and owner.id != method.id and owner.type != "function" -> owner.name
          method.parent != nil and element.(method.parent) != nil -> element.(method.parent).name
          true -> "?"
        end

      text(base <> "." <> (method.name |> String.split("(") |> hd()))
    end
  end

  # The structures that hold the same data as the element (see
  # SdmapCli.Similar.partners/4).
  defp similar(q, found) do
    with {:ok, element, by_id} <- structure(q, found) do
      all =
        SdmapCli.Similar.partners(
          element,
          by_id,
          found.whole.links,
          Map.get(found, :inferences, [])
        )

      {:ok, Enum.take(all, q.limit), length(all), no_inferencers_note(found)}
    end
  end

  # The families that hold the element, each with its structures in the
  # order of its elements.
  defp family(q, found) do
    with {:ok, element, by_id} <- structure(q, found) do
      all =
        for i <- SdmapCli.Similar.families(element, Map.get(found, :inferences, [])),
            do: %{inference: i, elements: Enum.map(i.elements, &by_id[&1])}

      {:ok, Enum.take(all, q.limit), length(all), no_inferencers_note(found)}
    end
  end

  defp structure(q, found) do
    elements = found.whole.elements

    with {:ok, element} <- Query.resolve(elements, q.arg),
         do: {:ok, element, Map.new(elements, &{&1.id, &1})}
  end

  defp no_inferencers_note(%{inferencers: [_ | _]}), do: []

  defp no_inferencers_note(_found),
    do:
      "note: the map has no estimates; list the similarity inferencer in the " <>
        ~s|configuration ("inferencers": [{"type": "similarity"}]) to estimate | <>
        "similar structures [no_inferencers]\n"

  # The note when entries fall back to the API of code (see
  # SdmapCore.Query.entries/5).
  defp fallback_note(false), do: []

  defp fallback_note(true),
    do:
      "note: the map exposes no endpoints, channels or triggers; listing its public API " <>
        "(Java, BEAM), as of a library (--technology selects contracts) [java_api]\n"

  ## JSON

  defp render("json", query, map, results, total, stale) do
    %{
      "format" => @format,
      "map" => map["name"],
      "sources" => for(s <- map["sources"], do: %{"id" => s["id"], "snapshot" => s["snapshot"]}),
      "query" => query_json(query),
      "results" => Enum.map(results, &result_json(query.command, &1)),
      "total" => total,
      "truncated" => total > length(results)
    }
    |> then(&if(stale, do: Map.put(&1, "stale", true), else: &1))
    |> CanonicalJson.encode!()
    |> Kernel.<>("\n")
  end

  defp render("text", query, _map, results, total, _stale) do
    lines = Enum.map(results, &result_text(query.command, &1))

    footer =
      if total > length(results),
        do: ["# #{total} results, showing #{length(results)}; raise --limit for more"],
        else: []

    Enum.map_join(List.flatten(lines) ++ footer, "", &(&1 <> "\n"))
  end

  defp query_json(q) do
    base =
      if q.command in ["views" | @estimates],
        do: %{"command" => q.command},
        else: %{"command" => q.command, "view" => q.view}

    Map.merge(base, query_extra(q))
  end

  defp depth_json(%{command: c}) when c in ["impact", "aspects"], do: %{}
  defp depth_json(q), do: %{"depth" => q.depth}

  defp query_extra(%{command: "complete"} = q), do: %{"word" => q.arg, "limit" => q.limit}

  defp query_extra(q) do
    case q.command do
      "find" ->
        %{"term" => q.arg, "types" => q.types, "limit" => q.limit}

      "show" ->
        %{"element" => q.arg}

      "entries" ->
        %{
          "types" => q.types,
          "technologies" => q.technologies,
          "exported" => q.exported,
          "limit" => q.limit
        }

      command when command in ["chain", "impact", "aspects"] ->
        Map.merge(%{"element" => q.arg, "limit" => q.limit}, depth_json(q))

      "path" ->
        %{"from" => hd(q.arg), "to" => List.last(q.arg), "limit" => q.limit, "depth" => q.depth}

      "views" ->
        %{}

      command when command in @estimates ->
        %{"element" => q.arg, "limit" => q.limit}

      "links" ->
        %{
          "element" => q.arg,
          "types" => q.types,
          "limit" => q.limit,
          "direction" => Atom.to_string(q.direction),
          "depth" => q.depth
        }
    end
  end

  defp result_json("find", e), do: Element.to_json(e)

  defp result_json("complete", c),
    do: %{"references" => c.items, "total" => c.total, "common" => c.common}

  defp result_json("show", d) do
    %{
      "element" => Element.to_json(d.element),
      "ancestors" => Enum.map(d.ancestors, &summary/1),
      "links" => %{"in" => d.links_in, "out" => d.links_out}
    }
  end

  defp result_json("links", hop) do
    %{
      "depth" => hop.depth,
      "direction" => Atom.to_string(hop.direction),
      "link" => Link.to_json(hop.link),
      "via" => hop.via.id,
      "element" => Element.to_json(hop.element)
    }
  end

  defp result_json("chain", step) do
    %{
      "depth" => step.depth,
      "link" => Link.to_json(step.link),
      "via" => step.via.id,
      "element" => Element.to_json(step.element),
      "seen" => step.seen,
      "ends" => step.ends,
      "dispatch" => step.dispatch
    }
    |> Map.merge(if Map.get(step, :resumed, false), do: %{"resumed" => true}, else: %{})
    |> Map.merge(abstract_json(step))
  end

  defp result_json("impact", r), do: ImpactOutput.impact_json(r, r.limit)
  defp result_json("path", r), do: ImpactOutput.path_json_result(r, r.limit)

  defp result_json("aspects", r) do
    %{
      "element" => summary(r.element),
      "interceptors" =>
        Enum.map(r.interceptors.items, fn i ->
          %{
            "place" => summary(i.place),
            "link" => Link.to_json(i.link),
            "code" => i.code && summary(i.code)
          }
        end),
      "interceptors_total" => r.interceptors.total,
      "places" => Enum.map(r.places.items, &summary/1),
      "places_total" => r.places.total
    }
  end

  defp result_json("views", view),
    do: %{"name" => view.name, "layers" => view.layers, "abstractions" => view.abstractions}

  defp result_json("entries", entry),
    do: %{
      "element" => Element.to_json(entry.element),
      "methods" => Enum.map(entry.methods, &summary/1)
    }

  defp result_json("similar", %{inference: nil} = s),
    do: %{"element" => Element.to_json(s.element), "estimate" => false, "proven" => s.proven}

  defp result_json("similar", %{inference: i} = s) do
    %{
      "element" => Element.to_json(s.element),
      "estimate" => true,
      "inference" => i.id,
      "value" => i.value,
      "method" => i.method,
      "model" => i.model,
      "attributes" => i.attributes
    }
  end

  defp result_json("family", f) do
    i = f.inference

    %{
      "inference" => i.id,
      "value" => i.value,
      "method" => i.method,
      "model" => i.model,
      "elements" => Enum.map(f.elements, &Element.to_json/1),
      "attributes" => i.attributes
    }
  end

  # The fields of a step of the chain in a view with abstractions.
  defp abstract_json(%{shown: shown} = step) do
    %{
      "shown" => shown.id,
      "condition" => condition_json(step.condition),
      "after" => step.after,
      "then" => step.then && step.then.id,
      "while" => Enum.map(step.while, &if(is_binary(&1), do: &1, else: &1.id)),
      "end" => step.end,
      "calls" => step.calls
    }
  end

  defp abstract_json(_step), do: %{}

  defp condition_json(:always), do: "always"
  defp condition_json(condition), do: condition

  defp summary(e), do: %{"id" => e.id, "type" => e.type, "key" => e.key, "name" => e.name}

  ## Text

  defp result_text("find", e), do: element_line(e)

  # The references as they are, without escapes or cuts, so that a shell
  # can insert them; they hold no control characters. If they were cut, a
  # last line gives their number and, after a tab, their common prefix.
  defp result_text("complete", %{items: items, total: total} = c) do
    footer =
      if total > length(items),
        do: ["# #{total} results, showing #{length(items)}; common prefix:\t" <> c.common],
        else: []

    items ++ footer
  end

  defp result_text("show", d) do
    e = d.element

    [
      "id\t#{e.id}",
      "type\t#{e.type}",
      "key\t#{text(e.key)}",
      "name\t#{text(e.name)}",
      "source\t#{e.source}",
      "layers\t#{Enum.join(e.layers, ", ")}",
      "parents\t" <> Enum.map_join(d.ancestors, " > ", &"#{&1.type} #{text(&1.name)}")
    ] ++
      for(
        {k, v} <- Enum.sort(e.attributes),
        do: "attribute\t#{text(k)} = #{text(CanonicalJson.encode!(v))}"
      ) ++
      ["links out\t" <> counts(d.links_out), "links in\t" <> counts(d.links_in)]
  end

  defp result_text("links", hop) do
    Enum.join(
      [
        hop.depth,
        hop.direction,
        hop.link.type,
        element_line(hop.element),
        "via " <> short(hop.via.id)
      ],
      "\t"
    )
  end

  # One line per step, indented by depth, so that the chain reads as a tree.
  defp result_text("chain", %{shown: _} = step) do
    line = [String.duplicate("  ", step.depth - 1) <> step.link.type, element_line(step.shown)]
    Enum.join(line ++ abstract_notes(step), "\t")
  end

  defp result_text("chain", step) do
    note =
      if(step.dispatch, do: ["(by dispatch)"], else: []) ++
        intercept_note(step.link) ++
        runs_note(step.link) ++
        if(step.resumed, do: ["(goes on)"], else: []) ++
        cond do
          step.seen -> ["(shown above)"]
          step.ends -> ["(ends the chain)"]
          true -> []
        end

    Enum.join(
      [String.duplicate("  ", step.depth - 1) <> step.link.type, element_line(step.element)] ++
        note,
      "\t"
    )
  end

  defp result_text("impact", r), do: ImpactOutput.impact_text(r, r.label, r.limit, r.color)

  # What intercepts, one line per place and interceptor, from the outside
  # in; then where the element intercepts, one line each.
  defp result_text("aspects", r) do
    intercepted =
      for i <- r.interceptors.items do
        code = if i.code, do: element_line(i.code), else: short(i.link.from)

        Enum.join(
          ["intercepted", text(i.place.key), code] ++
            intercept_note(i.link) ++ settings(i.link) ++ objects(i.link),
          "\t"
        )
      end

    places = for p <- r.places.items, do: "intercepts\t" <> element_line(p)

    lines =
      intercepted ++
        more(r.interceptors, "interceptors") ++ places ++ more(r.places, "places")

    if lines == [], do: "no cross-cutting behaviour", else: Enum.join(lines, "\n")
  end

  defp result_text("path", r), do: ImpactOutput.path_text(r, r.label, r.limit, r.color)

  defp result_text("views", view) do
    Enum.join(
      [view.name, "layers " <> names(view.layers), "abstractions " <> names(view.abstractions)],
      "\t"
    )
  end

  defp result_text("entries", entry) do
    element_line(entry.element) <> "\t" <> Enum.map_join(entry.methods, ", ", &text(&1.key))
  end

  defp result_text("similar", %{inference: nil} = s),
    do: "proven\t#{s.proven}\t" <> element_line(s.element) <> field_pairs(s)

  defp result_text("similar", %{inference: i} = s),
    do:
      "#{SdmapCli.Similar.approx(i.value)}\t#{i.method}\t" <>
        element_line(s.element) <> field_pairs(s)

  # A family as a matrix: a line with its value, a line per structure, then
  # a line per meaning with the field of each structure (`-` for none), in
  # the order of the structures.
  defp result_text("family", f) do
    i = f.inference
    meanings = List.wrap(i.attributes["meanings"])

    [
      "#{SdmapCli.Similar.approx(i.value)}\t#{i.method}\tfamily of #{length(f.elements)}\t#{short(i.id)}"
    ] ++
      for(e <- f.elements, do: "  structure\t" <> element_line(e)) ++
      for m <- meanings do
        by_element = Enum.group_by(List.wrap(m["fields"]), & &1["element"], & &1["field"])
        cells = for e <- f.elements, do: meaning_cell(by_element[e.id])
        Enum.join(["  meaning", text(m["name"]) | cells], "\t")
      end
  end

  defp meaning_cell(nil), do: "-"
  defp meaning_cell(names), do: Enum.map_join(names, ", ", &text/1)

  # The field pairs, the asked element's field first.
  defp field_pairs(%{pairs: [_ | _] = pairs}),
    do:
      "\tfields " <>
        Enum.map_join(pairs, ", ", fn {mine, theirs, _} -> text("#{mine}=#{theirs}") end)

  defp field_pairs(_similar), do: ""

  # A method offering a contract is shown as its bean, and named; a use of
  # a contract says when and after what it happens, and how the chain ends.
  defp abstract_notes(step) do
    if SdmapSpec.Contract.concept(step.element.type) == nil,
      do: offer_notes(step),
      else: use_notes(step)
  end

  defp offer_notes(step) do
    method = if step.shown.id != step.element.id, do: ["(#{text(step.element.name)})"], else: []
    method ++ if(step.seen, do: ["(shown above)"], else: [])
  end

  defp use_notes(step) do
    [
      condition_text(step.condition),
      if(step.after != [], do: "after " <> Enum.map_join(step.after, ", ", &text/1)),
      if(step.then, do: "then, after " <> text(step.then.name)),
      while_text(step.while),
      end_text(step)
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp while_text([]), do: nil

  defp while_text(uses) do
    names = Enum.map_join(uses, ", ", &if(is_binary(&1), do: &1, else: text(&1.name)))
    "while #{names} #{if match?([_], uses), do: "runs", else: "run"}"
  end

  defp end_text(%{seen: true}), do: "(shown above)"
  defp end_text(%{end: "data"}), do: "(ends the chain)"
  defp end_text(%{end: "no_provider"}), do: "(no provider in the map)"
  defp end_text(_step), do: nil

  defp condition_text(nil), do: "(condition unknown)"
  defp condition_text(condition), do: text(Flow.text(condition))

  defp counts(by_type) when by_type == %{}, do: "none"

  defp counts(by_type),
    do: by_type |> Enum.sort() |> Enum.map_join(", ", fn {type, n} -> "#{type} #{n}" end)

  defp names([]), do: "none"
  defp names(names), do: Enum.join(names, ", ")

  defp element_line(e), do: Enum.join([e.type, text(e.key), text(e.name), short(e.id)], "\t")

  # How an intercepts link runs: its stage and phase, and whether the
  # analyzer could not tell for sure.
  defp intercept_note(%Link{type: "intercepts", attributes: a} = link) do
    phase = a["phase"] || "around"
    only = if phase == "after_throwing", do: ", only on failure", else: ""
    sure = if a["heuristic"], do: ", heuristic", else: ""

    on =
      case a["proceeds"] do
        "never" -> ", never proceeds"
        "possible" -> ", may not proceed"
        nil -> ""
      end

    ["(#{SdmapSdk.Aspect.Index.stage(link)}, #{phase}#{only}#{sure}#{on})"]
  end

  defp intercept_note(_link), do: []

  # Whether a step runs behind the code that intercepts it; `intercept_note/1`
  # says what only the link itself leaves open.
  defp runs_note(link) do
    a = link.attributes
    noted? = a["heuristic"] == true or a["phase"] == "after_throwing"

    case Aspects.runs(link) do
      :never -> ["(never runs)"]
      :possible when link.type != "intercepts" or not noted? -> ["(possible)"]
      _ -> []
    end
  end

  # The mechanism, events, binding, pattern and order of an intercepts link.
  defp settings(%Link{attributes: a} = link) do
    events = if a["event"], do: link |> SdmapSdk.Aspect.events() |> Enum.join(", ")

    for {k, v} <- [
          {"mechanism", a["mechanism"]},
          {"event", events},
          {"binding", a["binding"]},
          {"pattern", a["pattern"]},
          {"order", a["order"]}
        ],
        v != nil,
        do: "#{k} #{text(to_string(v))}"
  end

  defp objects(link),
    do: for(objects <- List.wrap(SdmapUml.Aspects.objects(link.attributes)), do: text(objects))

  defp more(%{items: items, total: total}, what) when total > length(items),
    do: ["… #{total - length(items)} more #{what}"]

  defp more(_page, _what), do: []

  defp short(id), do: binary_part(id, 0, 12)

  @doc """
  Text from the map, safe to print on one line: control characters
  (C0, DEL, C1) and the Unicode line and paragraph separators become
  `\\u{…}` escapes, and text longer than #{@max_text} characters is cut
  with `…`.
  """
  @spec text(String.t()) :: String.t()
  def text(value) do
    cut =
      if String.length(value) > @max_text,
        do: String.slice(value, 0, @max_text) <> "…",
        else: value

    for <<c::utf8 <- cut>>, into: "" do
      if c < 0x20 or c in 0x7F..0x9F or c in [0x2028, 0x2029],
        do: "\\u{" <> Integer.to_string(c, 16) <> "}",
        else: <<c::utf8>>
    end
  end
end
