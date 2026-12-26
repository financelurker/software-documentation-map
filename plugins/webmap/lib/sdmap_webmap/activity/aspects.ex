# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity.Aspects do
  @moduledoc """
  The cross-cutting behaviour of methods (see the specification's
  "Cross-cutting behaviour"), as the page draws it in activities: a frame
  for each piece of code that intercepts a method, around the method's
  whole activity and around each call of it.

  `index/2` gathers, from the map's `intercepts` links, what intercepts
  each method: the links to the method itself and to the elements it is
  in (its class, package, artifact, and the components that represent
  them), as `SdmapSdk.Aspect.Index` resolves them (with a link's `scope`),
  and, for the activity of a method, the links to the contracts
  that it offers (`exposes`, `listens`, `handles`) with `side: "in"`.

  Each frame is `[label, kind, detail]`, from the outside in, as
  `SdmapUml.Aspects` makes it, the same as in Mermaid sequence diagrams.

  A call that leaves code (`requests`, `publishes`) passes what intercepts
  the clients it goes through, then what intercepts its contract with
  `side: "out"` (`SdmapSdk.Aspect.Index.outgoing/2`): `leaving/3` gives
  those frames, the clients' outside, for the page to draw round the
  call's effect.

  Inside them, a call of a method that reads or writes through the life
  of entity objects has a frame for the callbacks that run there
  (`SdmapUml.Aspects.callbacks/2`), as `SdmapUml.Aspects.json/1` writes it:
  `[label, "callbacks", events, before, after]`.
  """

  alias SdmapReach.Passing
  alias SdmapSdk.Aspect.Index
  alias SdmapUml.Aspects

  @typedoc "What intercepts methods and contracts, by element id."
  @type t :: %{
          methods: %{String.t() => [entry()]},
          contracts: %{String.t() => [entry()]},
          offered: %{String.t() => [String.t()]},
          callbacks: %{String.t() => [Aspects.callbacks()]},
          leaving: %{{String.t(), String.t()} => [list()]},
          intercepted: %{String.t() => {[String.t()], non_neg_integer()}},
          object: (String.t(), String.t() -> Passing.at())
        }

  @typedoc "One frame, as `SdmapUml.Aspects` describes a link."
  @type entry :: Aspects.entry()

  # How many of the methods that code intercepts its activity names.
  @shown 8

  @offering ~w(exposes listens handles)
  @leaving ~w(requests publishes)
  @contracts ~w(operation channel dataset trigger)

  @doc """
  What intercepts each method and contract of the map. `object` gives the
  object that a method calls another on (`SdmapReach.Passing.lookup/2`).
  """
  @spec index(
          [SdmapSdk.Link.t()],
          %{String.t() => SdmapSdk.Element.t()},
          (String.t(), String.t() -> SdmapReach.Passing.at())
        ) :: t()
  def index(links, by_id, object \\ fn _from, _to -> nil end) do
    intercepts = for %SdmapSdk.Link{type: "intercepts"} = l <- links, do: l

    if intercepts == [] do
      %{
        methods: %{},
        contracts: %{},
        offered: %{},
        callbacks: %{},
        leaving: %{},
        intercepted: %{},
        object: object
      }
    else
      intercepts |> build(links, by_id) |> Map.put(:object, object)
    end
  end

  defp build(intercepts, links, by_id) do
    places = Index.new(by_id, links)

    {to_contracts, to_code} =
      Enum.split_with(intercepts, fn l ->
        match?(%{type: t} when t in @contracts, by_id[l.to])
      end)

    methods =
      for l <- to_code,
          entry = entry(l, by_id),
          m <- Index.places(places, l),
          reduce: %{},
          do: (acc -> Map.update(acc, m, [entry], &[entry | &1]))

    contracts =
      for l <- to_contracts,
          l.attributes["side"] == "in",
          entry = entry(l, by_id),
          reduce: %{},
          do: (acc -> Map.update(acc, l.to, [entry], &[entry | &1]))

    offered =
      for %SdmapSdk.Link{type: t, from: f, to: c} <- links,
          t in @offering,
          Map.has_key?(contracts, c),
          reduce: %{},
          do: (acc -> Map.update(acc, f, [c], &[c | &1]))

    %{
      methods: methods,
      contracts: contracts,
      offered: offered,
      callbacks: Aspects.callbacks(by_id, links),
      leaving: leaving_frames(intercepts, links, by_id, places),
      intercepted: intercepted(methods, by_id)
    }
  end

  # The methods that run where code goes on to what it intercepts (its
  # step `proceed`), by the id of that code and of each method that it
  # calls to do so: the first few by their keys, and how many there are.
  defp intercepted(methods, by_id) do
    marked =
      for {id, %{source: source, key: key, attributes: %{"steps" => _} = a}} <- by_id,
          nodes = for(%{"kind" => "proceed", "nodes" => [i | _]} <- a["steps"], do: i),
          nodes != [],
          into: %{},
          do: {{source, key}, {id, called_at(nodes, a["control_flow"]["nodes"])}}

    by_code =
      for {method, entries} <- methods,
          %{link: %{from: code}} <- entries,
          reduce: %{},
          do: (acc -> Map.update(acc, code, [method], &[method | &1]))

    for {code, methods} <- by_code,
        %{source: source, key: key} <- [by_id[code]],
        id <- going_on([key], source, marked, %{}),
        reduce: %{} do
      acc -> Map.update(acc, id, methods, &(methods ++ &1))
    end
    |> Map.new(fn {id, methods} ->
      methods = methods |> Enum.uniq() |> Enum.sort_by(&{by_id[&1].key, &1})
      {id, {Enum.take(methods, @shown), length(methods)}}
    end)
  end

  defp called_at(numbers, nodes) do
    nodes = List.to_tuple(nodes)
    for i <- numbers, %{"method" => key} <- [elem(nodes, i)], do: key
  end

  defp going_on([], _source, _marked, ids), do: Map.keys(ids)

  defp going_on([key | rest], source, marked, ids) do
    case marked[{source, key}] do
      {id, called} ->
        if is_map_key(ids, id),
          do: going_on(rest, source, marked, ids),
          else: going_on(called ++ rest, source, marked, Map.put(ids, id, true))

      nil ->
        going_on(rest, source, marked, ids)
    end
  end

  # The frames of each call that leaves code and passes any, by the ids
  # of the calling method and the contract.
  defp leaving_frames(intercepts, links, by_id, places) do
    intercepts_to = Enum.group_by(intercepts, & &1.to)

    access = %{
      element: &Map.get(by_id, &1),
      intercepts_to: &Map.get(intercepts_to, &1, []),
      represented_by: &Map.get(places.represented_by, &1, [])
    }

    for %SdmapSdk.Link{type: t} = l <- Enum.sort_by(links, &SdmapSdk.Link.sort_key/1),
        t in @leaving,
        {contract, clients} =
          access |> Index.outgoing(l) |> Enum.split_with(&Map.has_key?(&1.attributes, "side")),
        frames =
          frames(Enum.map(clients, &entry(&1, by_id))) ++
            frames(Enum.map(contract, &entry(&1, by_id))),
        frames != [],
        reduce: %{} do
      acc -> Map.put_new(acc, {l.from, l.to}, frames)
    end
  end

  defp entry(link, by_id), do: Aspects.entry(link, by_id)

  @doc """
  The frames of a method's activity, outermost first: what intercepts the
  method and the contracts it offers, as `json` writes each frame, or `[]`.
  """
  @spec own(t(), String.t(), (Aspects.frame() -> list())) :: [list()]
  def own(index, method_id, json \\ & &1.json),
    do: index |> own_entries(method_id) |> frames(json)

  @doc "The ids of the code that those frames stand for, without what never runs."
  @spec own_code(t(), String.t()) :: [String.t()]
  def own_code(index, method_id) do
    {links, _place} = index |> own_entries(method_id) |> Enum.map(& &1.link) |> Index.runs()
    for {link, runs} <- links, runs != :never, do: link.from
  end

  defp own_entries(index, method_id) do
    contracts = Map.get(index.offered, method_id, [])

    passed(index, method_id, nil, nil) ++
      Enum.flat_map(contracts, &Map.get(index.contracts, &1, []))
  end

  @doc """
  The frames around a call of `callee` from the method `caller` (nil for
  code outside the map), outermost first, and whether the code they stand for lets it run
  (`SdmapSdk.Aspect.Index.runs/1`). Only what the call passes is there
  (`SdmapReach.Passing.passes/4`): a call on the same object does not pass
  a proxy. The callbacks of the callee's accesses come last.
  `json` writes each frame but these. With the key of a `class`, the call
  is one on an object of that class.
  """
  @spec call(
          t(),
          String.t(),
          String.t() | nil,
          SdmapSdk.Element.t() | nil,
          (Aspects.frame() -> list()),
          String.t() | nil
        ) :: {[list()], Index.runs()}
  def call(index, callee, callee_class, caller, json \\ & &1.json, class \\ nil) do
    entries = passed(index, callee, callee_class, caller, class)
    {_links, runs} = entries |> Enum.map(& &1.link) |> Index.runs()
    {frames(entries, json) ++ callbacks(index, callee), runs}
  end

  @doc """
  What the code of a frame does before and after what it frames, each
  entry with the key of its effects there (see
  `SdmapWebmap.Activity.effects/6`), in the order it runs, without what
  never runs. Code round it whose place to go on is not known counts as
  before it.
  """
  @spec sides(Aspects.frame(), map()) :: {[{entry(), term()}], [{entry(), term()}]}
  def sides(%{entries: entries}, effects) do
    {before, later} =
      entries |> Enum.reject(&(&1.runs == :never)) |> Enum.split_with(&Aspects.before?(&1.link))

    split? = fn %{link: %{from: id}} ->
      is_map_key(effects, {:ahead, id}) or is_map_key(effects, {:behind, id})
    end

    {for(e <- before, do: {e, if(split?.(e), do: {:ahead, e.link.from}, else: e.link.from)}),
     for(e <- before, split?.(e), do: {e, {:behind, e.link.from}}) ++
       for(e <- later, do: {e, e.link.from})}
  end

  defp passed(index, callee, callee_class, caller, class \\ nil) do
    at = caller && index.object.(caller.id, callee)
    at = if class, do: Passing.on(at, [class]), else: at
    caller_class = caller && caller.parent

    index.methods
    |> Map.get(callee, [])
    |> Enum.flat_map(fn entry ->
      case Passing.passes(entry.link, at, caller_class, callee_class) do
        :yes -> [entry]
        :maybe -> [Aspects.possible(entry)]
        :no -> []
      end
    end)
  end

  @doc """
  What a call of `callee` runs (see `call/4`), if something intercepts it:
  the ids of the code that intercepts it, and of the callee, without what
  never runs; else `nil`.
  """
  @spec running(t(), String.t(), String.t() | nil, SdmapSdk.Element.t() | nil) ::
          [String.t()] | nil
  def running(index, callee, callee_class, caller) do
    case passed(index, callee, callee_class, caller) do
      [] ->
        nil

      entries ->
        {links, place} = entries |> Enum.map(& &1.link) |> Index.runs()

        for {id, runs} <- [{callee, place} | Enum.map(links, fn {l, r} -> {l.from, r} end)],
            runs != :never,
            do: id
    end
  end

  @doc "The callback frames round a call of a method, as JSON, or `[]`."
  @spec callbacks(t(), String.t()) :: [list()]
  def callbacks(index, method_id),
    do: index |> Map.get(:callbacks, %{}) |> Map.get(method_id, []) |> Enum.map(&Aspects.json/1)

  @doc """
  The frames round a call from the method `method_id` that leaves code
  to the contract `contract_id`, outermost first, as JSON, or `[]`.
  """
  @spec leaving(t(), String.t(), String.t()) :: [list()]
  def leaving(index, method_id, contract_id),
    do: index |> Map.get(:leaving, %{}) |> Map.get({method_id, contract_id}, [])

  defp frames(entries, json \\ & &1.json), do: entries |> Aspects.frames() |> Enum.map(json)
end
