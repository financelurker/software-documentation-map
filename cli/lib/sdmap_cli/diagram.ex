# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Diagram do
  @moduledoc """
  `sdmap diagram sequence ENTRY`: the Mermaid sequence diagram of an entry
  point or a method, from the built map. With `--structures`, the output
  is Markdown instead: each sequence diagram under a heading, then, for
  each method it sends a message to whose parameters or result refer to
  classes of the map, the class diagram of that data structure
  (`SdmapUml.Structure`), each once, in the order of their first message.

  `sdmap diagram structure ENTRY`: the Mermaid class diagram of the data
  structure of one method, class or data type, named by id, key or name,
  or a method as `Class#method` (the class by key or name, the method by
  name with or without parameter types).

  `sdmap diagram structure ENTRY --similar`: Markdown instead, a table of a
  class, table or message and the structures that hold the same data,
  proven or estimated, a column each ("compare all", see
  `SdmapCli.Similar.table/3`). It reads the whole map, with its estimates,
  from the map cache, or builds it; the map server leaves it to the client.

  `--view NAME` picks the view, as for `sdmap query`; without it, the first
  one. In a view with abstractions (the default `augmented` of a map with
  Spring beans), the diagram shows the chain from contract to contract
  (`SdmapCli.Diagram.Abstract`); in a view without (`code`), every call
  (`SdmapUml.Sequence`).

  Without the map server, the map comes from the map cache, or is built if
  the cache does not have it (as `sdmap build` would, without outputs). With
  a running map server, it comes from the server's index, and only the
  part of the map the diagram can reach is read (see `served/1`); the
  diagram is the same.
  """

  alias SdmapCli.Diagram.Abstract
  alias SdmapCore.Query
  alias SdmapCore.Query.Index
  alias SdmapSdk.Element
  alias SdmapUml.{Mermaid, Sequence, Signature, Structure}

  # How many entries an unknown entry lists.
  @listed 10

  @typedoc """
  Where the diagram gets its map from: the
  diagnostics of the analysis, whether the map is stale, the starts of an
  entry (`{:ok, starts}`, or an error message) and, for these starts and a
  depth, `{by_id, calls, crossings, dispatches, builders, aspects}` as
  `SdmapUml.Sequence.mermaid/8` takes them, and for a view name (or `nil`) what the abstract diagram needs:
  `nil` for a view without abstractions, else the whole map (as for
  `SdmapCore.Query.chain/4`) and the element that shows an element in the
  view; or why there is no map.
  """
  @type source ::
          (-> {:ok,
               %{
                 diagnostics: [SdmapSdk.Diagnostic.t()],
                 stale: boolean(),
                 starts: (String.t() -> {:ok, [Sequence.entry()]} | {:error, String.t()}),
                 graph: ([Sequence.entry()], pos_integer() ->
                           {map(), map(), map(), map(), map(), Sequence.interceptors() | nil}),
                 abstract: (String.t() | nil -> {:ok, abstract() | nil} | {:error, String.t()}),
                 structures: (-> structures())
               }}
              | {:error, [SdmapSdk.Diagnostic.t()]})

  @typedoc "The whole map and the element that shows an element in the view."
  @type abstract :: %{
          elements: SdmapCore.Query.map_data(),
          links: [SdmapSdk.Link.t()],
          owner: (String.t() -> SdmapSdk.Element.t() | nil)
        }

  @typedoc """
  What structures need of the map: the methods, classes and data types an
  entry names (`find`), the resolver of `SdmapUml.Structure`, and an
  element by id.
  """
  @type structures :: %{
          find: (String.t() -> [Element.t()]),
          resolve: Structure.resolver(),
          element: (String.t() -> Element.t() | nil)
        }

  @structure_types ~w(function unit data_type)

  @uses ~w(requests publishes)
  @offers ~w(exposes listens)

  @doc """
  Writes the diagram of `entry`, from the query index in the cache if
  there is one (see `SdmapCli.Store`), otherwise as `direct/2` reads the map.
  Returns the exit code, standard output and standard error.
  """
  @spec run(String.t(), String.t(), keyword(), [module()]) ::
          {non_neg_integer(), iodata(), iodata()}
  def run("structure", entry, opts, plugins) do
    if Keyword.get(opts, :similar, false),
      do: similar(entry, opts, plugins),
      else: run_diagram("structure", entry, opts, plugins)
  end

  def run(kind, entry, opts, plugins), do: run_diagram(kind, entry, opts, plugins)

  defp run_diagram(kind, entry, opts, plugins) do
    direct = fn -> execute(kind, entry, opts, direct(plugins, opts)) end

    if Keyword.get(opts, :no_cache, false) do
      direct.()
    else
      SdmapCli.Store.answer(
        Keyword.get(opts, :config, "sdmap.json"),
        plugins,
        fn store -> execute(kind, entry, opts, served(%{map: store, stale: false})) end,
        direct
      )
    end
  end

  # The table of a structure and its partners, from the whole map.
  defp similar(entry, opts, plugins) do
    config_path = Keyword.get(opts, :config, "sdmap.json")
    cache = [cache: not Keyword.get(opts, :no_cache, false)]

    case SdmapCore.build_map(config_path, plugins, cache) do
      {:ok, _config, built} ->
        diagnostics = Enum.map(built.diagnostics, &[SdmapCli.format(&1), "\n"])
        code = if Enum.any?(built.diagnostics, &(&1.severity == :error)), do: 1, else: 0
        similar_table(built, entry, diagnostics, code)

      {:error, diagnostics} ->
        {2, [], Enum.map(diagnostics, &[SdmapCli.format(&1), "\n"])}
    end
  end

  defp similar_table(built, entry, diagnostics, code) do
    case Query.resolve(built.elements, entry) do
      {:ok, element} ->
        if SdmapCli.Similar.structure?(element),
          do: {code, similar_markdown(built, element), [diagnostics, no_estimates(built.map)]},
          else:
            {2, [],
             [diagnostics, "error: #{inspect(entry)} is no class, table or message of the map\n"]}

      {:error, {:not_found, _}} ->
        {2, [], [diagnostics, "error: no element #{inspect(entry)} in the map\n"]}

      {:error, {:ambiguous, _, candidates}} ->
        names = Enum.map_join(candidates, "", &"  #{&1.type} #{SdmapCli.Query.text(&1.key)}\n")
        {2, [], [diagnostics, "error: #{inspect(entry)} names several elements:\n", names]}
    end
  end

  defp similar_markdown(built, element) do
    by_id = Map.new(built.elements, &{&1.id, &1})
    partners = SdmapCli.Similar.partners(element, by_id, built.links, built.inferences)
    SdmapCli.Similar.table(element, partners, &SdmapCli.Query.text/1)
  end

  defp no_estimates(%{"inferencers" => [_ | _]}), do: []

  defp no_estimates(_map),
    do:
      "note: the map has no estimates; list the similarity inferencer in the " <>
        "configuration to estimate similar structures [no_inferencers]\n"

  @doc "The map from the cache, or built, for this one diagram."
  @spec direct([module()], keyword()) :: source()
  def direct(plugins, opts) do
    config_path = Keyword.get(opts, :config, "sdmap.json")
    cache = [cache: not Keyword.get(opts, :no_cache, false)]

    fn ->
      with {:ok, config, built} <- SdmapCore.build_map(config_path, plugins, cache) do
        %{elements: elements, links: links} = built

        {:ok,
         %{
           diagnostics: built.diagnostics,
           stale: false,
           starts: fn entry ->
             entries = Sequence.entry_points(elements, links)

             sequence_starts(
               entry,
               named(entries, entry),
               fn -> listed(Query.entries(elements, links, [], @listed)) end,
               &methods(elements, &1)
             )
           end,
           graph: fn _starts, _depth ->
             {Map.new(elements, &{&1.id, &1}), Sequence.calls(links),
              Sequence.crossings(elements, links),
              Sequence.dispatches(elements, links, built.call_targets),
              SdmapUml.Prepare.builders(elements),
              Sequence.aspects(elements, links, built.call_targets)}
           end,
           abstract: &direct_abstract(config, elements, links, &1),
           structures: fn -> direct_structures(elements, links) end
         }}
      end
    end
  end

  defp direct_structures(elements, links) do
    by_id = Map.new(elements, &{&1.id, &1})

    %{
      find: fn query ->
        case Enum.filter(elements, &(&1.type in @structure_types and query in names(&1))) do
          [] ->
            with {:ok, class_ref, method} <- member_query(query) do
              classes =
                for e <- elements,
                    e.type == "unit",
                    class_ref in names(e),
                    into: MapSet.new(),
                    do: e.id

              Enum.filter(
                elements,
                &(&1.type == "function" and MapSet.member?(classes, &1.parent) and
                    method_named?(&1, method))
              )
            end

          found ->
            found
        end
        |> List.wrap()
      end,
      resolve: Structure.resolver(elements, links),
      element: &Map.get(by_id, &1)
    }
  end

  defp names(element), do: [element.id, element.key, element.name]

  # `Class#method`: the class and the method.
  defp member_query(query) do
    case String.split(query, "#") do
      [class, method] when class != "" and method != "" -> {:ok, class, method}
      _ -> []
    end
  end

  # A method by its name, with or without its parameter types.
  defp method_named?(method, name),
    do: name in [method.name, method.name |> String.split("(", parts: 2) |> hd()]

  defp direct_abstract(config, elements, links, view_name) do
    views = SdmapCore.Build.views(config.views, elements, links)

    with {:ok, view} <- SdmapCli.View.select(views, view_name) do
      if view.abstractions == [] do
        {:ok, nil}
      else
        {shown, _links, shadows} = SdmapCli.View.project_with_shadows(elements, links, view)
        by_id = Map.new(shown, &{&1.id, &1})

        {:ok,
         %{
           elements: elements,
           links: links,
           owner: &Map.get(by_id, Map.get(shadows, &1, &1))
         }}
      end
    end
  end

  @doc """
  The map of a map server (see `SdmapCore.MapServer`), or of the query index
  in the cache (see `SdmapCore.QueryStore`). The starts come from
  the entry links; the graph holds what the diagram can reach from them:
  the methods within the depth (synthetic methods, which are inlined, do
  not count), with all their calls, the contracts they use and every
  method that offers a contract of the same contract id, the classes
  of these methods and the data types that represent them (for the
  calls that prepare a message, see `SdmapUml.Prepare`). `SdmapUml.Sequence` reads nothing else, so the diagram
  is the same as from the whole map.
  """
  @spec served(SdmapCore.MapServer.answer() | %{map: SdmapCore.QueryStore.t(), stale: false}) ::
          source()
  def served(%{map: loaded, stale: stale}) do
    fn ->
      index = loaded.index

      # Entries are read only when the entry is none of them.
      all_entries = fn -> listed(Query.entries(index, [], [], @listed)) end

      {:ok,
       %{
         diagnostics: loaded.diagnostics,
         stale: stale,
         starts: fn entry ->
           sequence_starts(entry, indexed_entry_points(index, entry), all_entries, fn query ->
             ([Index.element(index, query)] ++ Index.refs(index, :key, query))
             |> Enum.reject(&is_nil/1)
             |> methods(query)
             |> Enum.uniq_by(& &1.id)
             |> Enum.sort_by(& &1.id)
           end)
         end,
         graph: &reachable(index, &1, &2),
         abstract: &served_abstract(loaded, &1),
         structures: fn -> served_structures(index) end
       }}
    end
  end

  @entry_types ~w(operation channel trigger)
  @entry_links ~w(exposes listens handles)

  # The entry points that `query` names (by name, key or id), as
  # `SdmapUml.Sequence.entry_points/2` gives them from the whole map, read
  # from the index: only the named elements and their links.
  defp indexed_entry_points(index, query) do
    named =
      ([Index.element(index, query)] ++
         Index.refs(index, :key, query) ++ Index.refs(index, :name, query))
      |> Enum.reject(&is_nil/1)
      |> Enum.filter(&(&1.type in @entry_types))
      |> Enum.uniq_by(& &1.id)

    exposed? = exposed(index, named)

    for element <- named,
        exposed?.(element),
        link <- Index.links(index, :in, element.id),
        link.type in @entry_links,
        method = Index.element(index, link.from),
        method != nil and method.type == "function" do
      %{
        element: element,
        method: method,
        calls: Map.get(link.attributes, "calls"),
        beans: Map.get(link.attributes, "beans")
      }
    end
    |> Enum.uniq_by(&{&1.element.id, &1.method.id})
    |> Enum.sort_by(&{&1.element.name, &1.element.id, &1.method.id})
  end

  # Whether an entry element is exposed (SdmapSpec.Contract.exposed/2 over the
  # elements at entry links): one of the API of code (`java`, `beam`) only if
  # no element of another technology is at an entry link.
  defp exposed(_index, []), do: fn _ -> false end

  defp exposed(index, named) do
    api? = &SdmapSpec.Contract.api?(get_in(&1.attributes, ["contract", "technology"]))

    if Enum.any?(named, api?) do
      others? =
        index
        |> Index.entry_heads()
        |> Enum.any?(fn head ->
          not SdmapSpec.Contract.api?(head.technology) and
            Enum.any?(
              Index.links(index, :in, head.id) ++ Index.links(index, :out, head.id),
              &(&1.type in @entry_links)
            )
        end)

      &(not (others? and api?.(&1)))
    else
      fn _ -> true end
    end
  end

  # The same as direct_structures/2, from the index: a method by
  # `Class#method` through the search of keys (`pkg.Class#method(`).
  defp served_structures(index) do
    named = fn query ->
      ([Index.element(index, query)] ++
         Index.refs(index, :key, query) ++ Index.refs(index, :name, query))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq_by(& &1.id)
    end

    %{
      find: fn query ->
        case Enum.filter(named.(query), &(&1.type in @structure_types)) do
          [] ->
            with {:ok, class_ref, method} <- member_query(query) do
              simple = method |> String.split("(", parts: 2) |> hd()

              for class <- named.(class_ref),
                  class.type == "unit",
                  {id, _key, _lk, _ln} <-
                    Index.candidates(index, String.downcase("#{class.key}##{simple}("), [
                      "function"
                    ]),
                  m = Index.element(index, id),
                  m != nil and m.parent == class.id and method_named?(m, method),
                  do: m
            end

          found ->
            found
        end
        |> List.wrap()
      end,
      resolve: fn
        {:key, key} ->
          index
          |> Index.refs(:key, key)
          |> Enum.filter(&(&1.type in ["unit", "data_type"]))
          |> Enum.min_by(& &1.id, fn -> nil end)

        {:represented, id} ->
          index
          |> Index.links(:in, id)
          |> Enum.filter(&(&1.type == "represents"))
          |> Enum.map(&Index.element(index, &1.from))
          |> Enum.reject(&is_nil/1)
          |> Enum.min_by(& &1.id, fn -> nil end)

        {:container, name} ->
          Index.containers(index)[name]
      end,
      element: &Index.element(index, &1)
    }
  end

  defp served_abstract(loaded, view_name) do
    with {:ok, view} <- SdmapCli.View.select(Enum.map(loaded.views, & &1.view), view_name) do
      %{index: index} = Enum.find(loaded.views, &(&1.view == view))

      if view.abstractions == [],
        do: {:ok, nil},
        else:
          {:ok,
           %{
             elements: loaded.index,
             links: [],
             owner: &Index.element(index, Index.shadow(index, &1))
           }}
    end
  end

  defp methods(elements, query),
    do: Enum.filter(elements, &(&1.type == "function" and query in [&1.key, &1.id]))

  # The part of the map the diagrams of `starts` can reach, `depth` deep.
  defp reachable(index, starts, depth) do
    budgets = Map.new(starts, &{&1.method.id, depth})
    queue = Enum.map(starts, & &1.method)
    access = Index.aspect_access(index)
    {links, _budgets} = walk(queue, {index, access}, budgets, [])

    # The accesses through the life of entity objects of every method
    # called, also below the depth: their callbacks frame the call.
    {accesses, callbacks} =
      links
      |> Enum.filter(&(&1.type == "calls"))
      |> Enum.map(& &1.to)
      |> Enum.concat(Enum.map(starts, & &1.method.id))
      |> Enum.uniq()
      |> Enum.flat_map(&Index.links(index, :out, &1))
      |> lifecycle(access)

    links = Enum.uniq(links ++ callbacks)

    # What intercepts the methods reached and the elements that start.
    interceptors =
      links
      |> Enum.flat_map(&[&1.from, &1.to])
      |> Enum.concat(Enum.flat_map(starts, &[&1.method.id, &1.element.id]))
      |> Enum.uniq()
      |> Map.new(&{&1, SdmapSdk.Aspect.Index.resolve(access, &1)})
      |> Map.reject(fn {_, l} -> l == [] end)

    # What calls that leave code pass: what intercepts their clients and
    # their contracts with side "out" (rule 7).
    leaving =
      for l <- links,
          l.type in ["requests", "publishes"],
          o <- SdmapSdk.Aspect.Index.outgoing(access, l),
          do: o

    links = Enum.uniq(links ++ Enum.concat(Map.values(interceptors)) ++ leaving)

    reached = reached(index, links)

    ends =
      links
      |> Enum.flat_map(&[&1.from, &1.to])
      |> Enum.concat(Enum.map(starts, & &1.method.id))
      |> Enum.concat(reached |> Map.values() |> Enum.concat())

    elements = Index.elements(index, Enum.uniq(ends))

    classes =
      elements
      |> Enum.filter(&(&1.type == "function" and &1.parent != nil))
      |> Enum.map(& &1.parent)
      |> Enum.uniq()
      |> then(&Index.elements(index, &1))

    data_types =
      classes
      |> Enum.flat_map(&Index.links(index, :in, &1.id))
      |> Enum.filter(&(&1.type == "represents"))
      |> Enum.map(& &1.from)
      |> Enum.uniq()
      |> then(&Index.elements(index, &1))
      |> Enum.filter(&(&1.type == "data_type"))

    elements = Enum.uniq_by(elements ++ classes, & &1.id)
    links = Enum.sort_by(links, &{&1.from, &1.type, &1.to})
    by_id = Map.new(elements, &{&1.id, &1})
    callbacks = SdmapUml.Aspects.callbacks(by_id, accesses, access)
    implementations = SdmapReach.Dispatch.implementations(elements, links)

    reached =
      Map.new(reached, fn {call, ids} ->
        {call, ids |> Enum.map(&by_id[&1]) |> Enum.sort_by(&{&1.key, &1.id})}
      end)

    aspects =
      if interceptors == %{} and callbacks == %{} and leaving == [],
        do: nil,
        else: %{
          interceptors: &Map.get(interceptors, &1, []),
          callbacks: callbacks,
          outgoing: &SdmapSdk.Aspect.Index.outgoing(access, &1),
          proceeds: Sequence.proceeds(elements, links),
          object: index |> objects(links) |> SdmapReach.Passing.lookup(implementations)
        }

    {by_id, Sequence.calls(links), Sequence.crossings(elements, links),
     Sequence.dispatches(links, by_id, implementations, reached),
     SdmapUml.Prepare.builders(data_types), aspects}
  end

  # The objects that the calls among links are made on, as
  # `SdmapReach.Passing.find/2` has them from the whole map.
  defp objects(index, links) do
    for %{type: "calls"} = l <- links,
        object = Index.object(index, l.from, l.to),
        into: %{},
        do: {{l.from, l.to}, object}
  end

  # The ids of the methods that the dispatched calls among links reach, as
  # `SdmapReach.CallTargets.methods/2` has them from the whole map.
  defp reached(index, links) do
    for %{type: "calls", attributes: %{"dispatch" => true}} = l <- links,
        ids = Index.reaches(index, l.from, l.to),
        ids != nil,
        Enum.any?(Index.links(index, :in, l.to), &(&1.type in ["overrides", "implements"])),
        into: %{},
        do: {{l.from, l.to}, ids}
  end

  defp walk([], _index, budgets, acc), do: {acc, budgets}

  defp walk([method | queue], {index, access} = read, budgets, acc) do
    budget = Map.fetch!(budgets, method.id)

    advice = advice(index, access, method.id)

    out = Index.links(index, :out, method.id)
    {_accesses, callbacks} = lifecycle(out, access)
    calls = Enum.filter(out, &(&1.type == "calls"))
    uses = Enum.filter(out, &(&1.type in @uses))

    {reached, overrides} = dispatched(index, calls)

    offers =
      for l <- uses,
          contract = Index.element(index, l.to),
          c <- Index.contracts(index, Index.contract_id(contract)),
          o <- Index.links(index, :in, c.id),
          o.type in @offers,
          do: o

    next =
      for(
        id <-
          Enum.map(calls, & &1.to) ++
            Enum.map(overrides, & &1.from) ++
            reached ++ advice ++ callback_methods(index, callbacks),
        target = Index.element(index, id),
        do: {target, if(synthetic?(target), do: budget, else: budget - 1)}
      ) ++
        for o <- offers,
            target = Index.element(index, o.from),
            target.type == "function",
            do: {target, budget - 1}

    {queue, budgets} =
      Enum.reduce(next, {queue, budgets}, fn {target, b}, {queue, budgets} ->
        if b > 0 and b > Map.get(budgets, target.id, 0),
          do: {queue ++ [target], Map.put(budgets, target.id, b)},
          else: {queue, budgets}
      end)

    # The uses of the called methods tell a call of a declarative client
    # (such as a Feign method) from one of a method without code, also at
    # the last level.
    called_uses = for l <- calls, u <- Index.links(index, :out, l.to), u.type in @uses, do: u

    walk(queue, read, budgets, calls ++ overrides ++ uses ++ called_uses ++ offers ++ acc)
  end

  # The ids of the methods that the dispatched calls reach, where the index
  # has them, and for the others the links of every method that overrides
  # or implements the called one, directly or further down.
  defp dispatched(index, calls) do
    found =
      for l <- calls,
          Map.get(l.attributes, "dispatch") == true,
          do: {l.to, Index.reaches(index, l.from, l.to)}

    {for({_to, ids} <- found, id <- ids || [], do: id),
     for({to, nil} <- found, o <- index |> overriding(to, MapSet.new([to])) |> elem(1), do: o)}
  end

  # The accesses through the life of entity objects among links, and the
  # callbacks that run there.
  defp lifecycle(out, access) do
    accesses =
      Enum.filter(out, &(&1.type in ["reads", "writes"] and is_list(&1.attributes["lifecycle"])))

    callbacks =
      Enum.flat_map(accesses, fn l ->
        {before, later} = SdmapSdk.Aspect.Index.lifecycle(access, l)
        before ++ later
      end)

    if callbacks == [], do: {[], []}, else: {accesses, Enum.uniq(callbacks)}
  end

  # The callback methods among callbacks: they run at the level of the
  # method that accesses.
  defp callback_methods(index, callbacks) do
    for l <- callbacks,
        target = Index.element(index, l.from),
        target != nil and target.type == "function",
        do: target.id
  end

  # The methods that intercept the method `id`: they run at its level.
  defp advice(index, access, id) do
    for l <- SdmapSdk.Aspect.Index.resolve(access, id),
        target = Index.element(index, l.from),
        target != nil and target.type == "function",
        do: target.id
  end

  # The overrides and implements links to `id`, directly or further down.
  defp overriding(index, id, seen) do
    index
    |> Index.links(:in, id)
    |> Enum.filter(&(&1.type in ["overrides", "implements"]))
    |> Enum.reduce({seen, []}, fn l, {seen, acc} ->
      if MapSet.member?(seen, l.from) do
        {seen, [l | acc]}
      else
        {seen, below} = overriding(index, l.from, MapSet.put(seen, l.from))
        {seen, below ++ [l | acc]}
      end
    end)
  end

  defp synthetic?(element), do: "synthetic" in Map.get(element.attributes, "access", [])

  @doc """
  Writes the diagram of `entry` with the map from `source`. Returns the
  exit code, what goes to standard output and what goes to standard error.
  """
  @spec execute(String.t(), String.t(), keyword(), source()) ::
          {non_neg_integer(), iodata(), iodata()}
  def execute("structure", entry, _opts, source) do
    case source.() do
      {:ok, found} ->
        draw_structure(found, entry)

      {:error, diagnostics} when is_list(diagnostics) ->
        {2, [], Enum.map(diagnostics, &[SdmapCli.format(&1), "\n"])}
    end
  end

  def execute("sequence", entry, opts, source) do
    depth = Keyword.get(opts, :depth, 1)
    structures? = Keyword.get(opts, :structures, false)

    case source.() do
      {:ok, found} ->
        case found.abstract.(Keyword.get(opts, :view)) do
          {:ok, nil} -> draw(found, entry, depth, structures?)
          {:ok, abstract} -> draw_abstract(found, abstract, entry, depth, structures?)
          {:error, message} -> {2, [], ["error: ", message, "\n"]}
        end

      {:error, diagnostics} when is_list(diagnostics) ->
        {2, [], Enum.map(diagnostics, &[SdmapCli.format(&1), "\n"])}
    end
  end

  defp draw(found, entry, depth, structures?) do
    diagnostics = Enum.map(found.diagnostics, &[SdmapCli.format(&1), "\n"])
    stale = SdmapCli.Query.stale_warning(found.stale)

    case found.starts.(entry) do
      {:ok, starts} ->
        out = sequences(found, starts, depth, structures?)
        code = if Enum.any?(found.diagnostics, &(&1.severity == :error)), do: 1, else: 0
        {code, out, [diagnostics, stale]}

      {:error, message} ->
        {2, [], [diagnostics, stale, "error: ", message, "\n"]}
    end
  end

  # The diagrams of the starts; with structures, as Markdown.
  defp sequences(found, starts, depth, structures?) do
    {by_id, calls, crossings, dispatches, builders, aspects} =
      graph = found.graph.(starts, depth)

    sequence =
      &Sequence.mermaid(&1, depth, by_id, calls, crossings, dispatches, builders, aspects)

    if structures? do
      levels = if depth == 1, do: "1 level deep", else: "#{depth} levels deep"
      methods = Enum.flat_map(starts, &methods(&1, depth, graph))

      starts
      |> Enum.map(&section("#", &1.element.name, ": sequence, " <> levels, sequence.(&1)))
      |> Enum.intersperse("\n")
      |> Enum.concat(structure_sections(methods, found.structures.()))
    else
      starts |> Enum.map(sequence) |> Enum.intersperse("\n")
    end
  end

  defp methods(start, depth, {by_id, calls, crossings, dispatches, builders, aspects}),
    do: Sequence.methods(start, depth, by_id, calls, crossings, dispatches, builders, aspects)

  # The chain of `sdmap query chain` in the view, drawn: `depth` counts the
  # contracts crossed, so the chain goes two steps (a use and what offers
  # it) further for each.
  defp draw_abstract(found, abstract, entry, depth, structures?) do
    diagnostics = Enum.map(found.diagnostics, &[SdmapCli.format(&1), "\n"])
    stale = SdmapCli.Query.stale_warning(found.stale)

    opts = [
      depth: 2 * depth + 2,
      limit: Sequence.max_messages(),
      abstract: abstract.owner,
      label: &Signature.label/1
    ]

    case Query.chain(abstract.elements, abstract.links, entry, opts) do
      {:ok, start, page} ->
        shown = abstract.owner.(start.id) || start
        out = Abstract.mermaid(start, shown, page.items, page.total)

        out =
          if structures? do
            methods =
              [start | Enum.flat_map(page.items, &[Map.get(&1, :via), &1.element])]
              |> Enum.filter(&match?(%Element{type: "function"}, &1))
              |> Enum.uniq_by(& &1.id)

            [section("#", start.name, ": sequence", out)] ++
              structure_sections(methods, found.structures.())
          else
            out
          end

        code = if Enum.any?(found.diagnostics, &(&1.severity == :error)), do: 1, else: 0
        {code, out, [diagnostics, stale]}

      {:error, {:not_found, ref}} ->
        message =
          case found.starts.(entry) do
            {:error, message} -> message
            {:ok, _} -> "no element #{inspect(ref)} in the map"
          end

        {2, [], [diagnostics, stale, "error: ", message, "\n"]}

      {:error, {:ambiguous, ref, candidates}} ->
        names = Enum.map_join(candidates, "", &"  #{&1.type} #{SdmapCli.Query.text(&1.key)}\n")

        {2, [], [diagnostics, stale, "error: #{inspect(ref)} names several elements:\n", names]}
    end
  end

  # The class diagram of the structure that `entry` names.
  defp draw_structure(found, entry) do
    diagnostics = Enum.map(found.diagnostics, &[SdmapCli.format(&1), "\n"])
    stale = SdmapCli.Query.stale_warning(found.stale)
    code = if Enum.any?(found.diagnostics, &(&1.severity == :error)), do: 1, else: 0
    access = found.structures.()

    shown =
      entry
      |> access.find.()
      |> Enum.map(&(represented(&1, access) || &1))
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(&{&1.key, &1.id})

    case shown do
      [] ->
        {2, [],
         [
           diagnostics,
           stale,
           "error: no method, class or data type #{inspect(entry)} in the map\n"
         ]}

      [element] ->
        case Structure.of(element, access.resolve) do
          nil ->
            {2, [],
             [
               diagnostics,
               stale,
               "error: #{inspect(entry)} takes and gives no class of the map\n"
             ]}

          structure ->
            {code, Mermaid.structure(structure), [diagnostics, stale]}
        end

      several ->
        names = Enum.map_join(several, "", &"  #{&1.type} #{SdmapCli.Query.text(&1.key)}\n")
        {2, [], [diagnostics, stale, "error: #{inspect(entry)} names several elements:\n", names]}
    end
  end

  defp represented(%Element{type: "unit", id: id}, access),
    do: access.resolve.({:represented, id})

  defp represented(_element, _access), do: nil

  # A Markdown section for each method with a structure, each once.
  defp structure_sections(methods, access) do
    for method <- Enum.uniq_by(methods, & &1.id),
        structure = Structure.of(method, access.resolve),
        structure != nil do
      class =
        case method.parent && access.element.(method.parent) do
          %Element{type: "unit"} = class -> class
          _ -> nil
        end

      [
        "\n"
        | section(
            "## Structure:",
            Structure.title(method, class),
            "",
            Mermaid.structure(structure)
          )
      ]
    end
  end

  # A heading, with the name from the map as a code span so that it is not
  # read as Markdown or HTML, and a fenced Mermaid block.
  defp section(head, name, tail, mermaid) do
    name = String.replace(name, ["`", "\n", "\r"], " ")
    [head, " `", name, "`", tail, "\n\n```mermaid\n", mermaid, "```\n"]
  end

  # The entry points whose element has the given name, key or id; else the
  # methods with that key or id (`methods`), called by "Caller".
  # `named` are the entry points that `query` names; `entries` gives all
  # of them, needed only when there are none.
  defp sequence_starts(query, named, entries, methods) do
    case named do
      [] ->
        case methods.(query) do
          [] -> {:error, not_found(query, entries.())}
          found -> {:ok, for(m <- found, do: %{element: %{m | name: "Caller"}, method: m})}
        end

      found ->
        {:ok, found}
    end
  end

  defp named(entries, query),
    do: Enum.filter(entries, &(query in [&1.element.name, &1.element.key, &1.element.id]))

  # The entries an error lists: the first of `sdmap query entries`, as
  # it chooses and sorts them, and how many there are.
  defp listed(page), do: {Enum.map(page.items, & &1.element.name), page.total}

  defp not_found(query, {names, total}) do
    shown = Enum.map_join(names, "\n", &("  " <> &1))

    more =
      if total > length(names),
        do: "\n  … #{total - length(names)} more; sdmap query entries lists them",
        else: ""

    "no entry point and no method #{inspect(query)} in the map" <>
      if(total == 0,
        do: "; the map has no entry points",
        else: "; entry points:\n" <> shown <> more
      )
  end
end
