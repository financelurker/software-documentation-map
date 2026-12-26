# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Aspect.Index do
  @moduledoc """
  Where cross-cutting behaviour runs, in both directions (see the
  specification's "Cross-cutting behaviour"), so that every reader
  applies the same rules:

    * forward, `places/2`: the methods (or the contract) that an
      `intercepts` link stands for;
    * backward, `interceptors/2`: the `intercepts` links that apply to a
      method or a contract.

  A link to a method or a contract stands for itself, and so does a link
  with `mechanism: callback` to a class: it stands for the objects of the
  class (an event in their life, such as `persist`), not for its methods.
  A link to any other element stands for the methods within it (its descendants) and within
  what it `represents`, as `represents` does. A `scope` narrows that:
  with `represented_by`, to the methods of classes that a component with
  all these attribute values represents, such as the Spring beans in a
  package; with `methods`, to the methods that `counts?/2` keeps, such as
  those a proxy reaches. With `objects`, a link stands for its method only
  where that runs on objects of these classes, which the place that runs
  it decides, not this index.

  `resolve/2` answers the backward question through an `t:access/0`, for
  readers that do not hold the whole map, the same as `interceptors/2`.

  The index holds no order of its own: `interceptors/2` and `resolve/2`
  give links from the outside in (`outside_in/1`), `places/2` ids sorted.
  """

  alias SdmapSdk.{Aspect, Element, Link}

  @contracts ~w(operation channel dataset trigger)

  @enforce_keys [:by_id, :children, :represents, :represented_by, :methods, :contracts, :objects]
  defstruct @enforce_keys

  @typedoc "The index of a map's `intercepts` links."
  @type t :: %__MODULE__{
          by_id: %{String.t() => Element.t()},
          children: %{String.t() => [String.t()]},
          represents: %{String.t() => [String.t()]},
          represented_by: %{String.t() => [String.t()]},
          methods: %{String.t() => [Link.t()]},
          contracts: %{String.t() => [Link.t()]},
          objects: %{String.t() => [Link.t()]}
        }

  @doc "The index of the `intercepts` links among `links`, over the elements `by_id`."
  @spec new(%{String.t() => Element.t()}, [Link.t()]) :: t()
  def new(by_id, links) do
    {represents, represented_by} =
      for %Link{type: "represents", from: f, to: t} <- links, reduce: {%{}, %{}} do
        {down, up} -> {add(down, f, t), add(up, t, f)}
      end

    children =
      for %Element{parent: p, id: id} when p != nil <- Map.values(by_id),
          reduce: %{},
          do: (acc -> add(acc, p, id))

    index = %__MODULE__{
      by_id: by_id,
      children: children,
      represents: represents,
      represented_by: represented_by,
      methods: %{},
      contracts: %{},
      objects: %{}
    }

    intercepts = for %Link{type: "intercepts"} = l <- links, do: l

    {methods, contracts, objects} =
      Enum.reduce(intercepts, {%{}, %{}, %{}}, fn l, {methods, contracts, objects} ->
        cond do
          contract?(by_id[l.to]) -> {methods, add(contracts, l.to, l), objects}
          objects?(l, by_id[l.to]) -> {methods, contracts, add(objects, l.to, l)}
          true -> {Enum.reduce(places(index, l), methods, &add(&2, &1, l)), contracts, objects}
        end
      end)

    %{
      index
      | methods: sort_links(methods),
        contracts: sort_links(contracts),
        objects: sort_links(objects)
    }
  end

  @doc """
  The ids of the places that an `intercepts` link stands for: the
  contract it leads to, the class whose objects a callback stands for, or
  the methods, sorted.
  """
  @spec places(t(), Link.t()) :: [String.t()]
  def places(%__MODULE__{} = index, %Link{to: to} = link) do
    if contract?(index.by_id[to]) or objects?(link, index.by_id[to]) do
      [to]
    else
      index
      |> methods_in(to)
      |> Enum.filter(&in_scope?(index, &1, link.attributes["scope"]))
      |> Enum.sort()
    end
  end

  @doc """
  The `intercepts` links that apply to a method, a contract or the objects
  of a class (callbacks), from the outside in (`outside_in/1`).
  """
  @spec interceptors(t(), String.t()) :: [Link.t()]
  def interceptors(%__MODULE__{} = index, id),
    do:
      Map.get(index.methods, id) || Map.get(index.contracts, id) || Map.get(index.objects, id, [])

  @typedoc """
  How `resolve/2` reads a map, so that a reader that does not hold the
  whole map in memory (such as an index on disk) gets the same answers:

    * `element`: the element with an id, or `nil`;
    * `intercepts_to`: the `intercepts` links that lead to an id;
    * `represented_by`: the ids of the elements that `represents` an id;
    * `mapped_by` (for `lifecycle/2`): the ids of the elements with a
      `maps` link to an id.
  """
  @type access :: %{
          required(:element) => (String.t() -> Element.t() | nil),
          required(:intercepts_to) => (String.t() -> [Link.t()]),
          required(:represented_by) => (String.t() -> [String.t()]),
          optional(:mapped_by) => (String.t() -> [String.t()])
        }

  @doc """
  The `intercepts` links that apply to a method, a contract or the objects
  of a class, as `interceptors/2` gives them, read through `access`: the
  links to the element itself (for a class, those with `mechanism:
  callback`) and, for a method, to every element it is within (its
  ancestors, and what represents any of them, and their ancestors), that
  stand for the method under their `scope`.
  """
  @spec resolve(access(), String.t()) :: [Link.t()]
  def resolve(access, id) do
    case access.element.(id) do
      nil ->
        []

      %Element{type: type} when type in @contracts ->
        id |> access.intercepts_to.() |> outside_in()

      %Element{type: "unit"} = class ->
        id |> access.intercepts_to.() |> Enum.filter(&objects?(&1, class)) |> outside_in()

      %Element{type: "function"} = method ->
        [id]
        |> above(access, %{})
        |> Enum.flat_map(access.intercepts_to)
        |> Enum.filter(&covers?(access, method, &1))
        |> outside_in()

      _ ->
        []
    end
  end

  @doc """
  The `intercepts` links that apply where a call along `link` (such as a
  `requests` or `publishes` link) leaves code for the contract it leads
  to: those to each of its `clients` (the setup components the call goes
  through), then those to the contract with `side: "out"`, each group
  from the outside in.
  """
  @spec outgoing(access(), Link.t()) :: [Link.t()]
  def outgoing(access, %Link{to: to, attributes: attributes}) do
    clients =
      (attributes["clients"] || [])
      |> Enum.flat_map(access.intercepts_to)
      |> Enum.reject(&Map.has_key?(&1.attributes, "side"))
      |> Enum.uniq_by(&Link.sort_key/1)
      |> outside_in()

    contract = access |> resolve(to) |> Enum.filter(&(&1.attributes["side"] == "out"))
    clients ++ contract
  end

  # Every element a method is within: its ancestors, what represents any
  # of them, and so on, with the method itself.
  defp above([], _access, seen), do: seen |> Map.keys() |> Enum.sort()

  defp above([id | rest], access, seen) do
    if Map.has_key?(seen, id) do
      above(rest, access, seen)
    else
      parent =
        case access.element.(id) do
          %Element{parent: p} when p != nil -> [p]
          _ -> []
        end

      above(parent ++ access.represented_by.(id) ++ rest, access, Map.put(seen, id, true))
    end
  end

  defp covers?(_access, _method, %Link{attributes: %{"side" => _}}), do: false

  defp covers?(_access, %Element{id: id}, %Link{to: to, attributes: %{"mechanism" => "callback"}})
       when to != id,
       do: false

  defp covers?(access, method, %Link{attributes: a}) do
    case a["scope"] do
      nil -> true
      scope -> scope_holds?(access.element, access, method, scope)
    end
  end

  defp scope_holds?(lookup, access, method, scope) when is_map(scope) do
    represented_by = scope["represented_by"]
    methods = scope["methods"]

    narrows?(scope) and
      (represented_by == nil or
         represented_via?(lookup, access.represented_by, method, represented_by)) and
      (methods == nil or counts?(method, methods))
  end

  defp scope_holds?(_lookup, _access, _method, _scope), do: false

  defp represented_via?(lookup, represented_by, %Element{parent: class}, wanted)
       when class != nil and map_size(wanted) > 0,
       do: class |> represented_by.() |> Enum.any?(&matches?(lookup.(&1), wanted))

  defp represented_via?(_lookup, _represented_by, _method, _wanted), do: false

  @stages %{"transport" => 0, "dispatch" => 1, "invocation" => 2, "handling" => 3}

  @doc """
  The callbacks that run where a `reads` or `writes` link with
  `lifecycle` accesses data (rule 8 of the specification's "Following a
  chain"), split into those before the access (`before`, `around`) and
  those after it, each from the outside in: the callbacks of the classes
  that map the data (`mapped_by`) and that the `lifecycle` names, whose
  events meet the events it names. Any other link has none.
  """
  @spec lifecycle(access(), Link.t()) :: {[Link.t()], [Link.t()]}
  def lifecycle(access, %Link{type: type, to: to, attributes: %{"lifecycle" => entries}})
      when type in ["reads", "writes"] and is_list(entries) do
    events = Map.new(entries, &{&1["entity"], &1["events"] || []})
    mapped_by = Map.get(access, :mapped_by, fn _ -> [] end)

    to
    |> mapped_by.()
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.flat_map(&callbacks(access, &1, events))
    |> Enum.uniq_by(&Link.sort_key/1)
    |> outside_in()
    |> Enum.split_with(&((&1.attributes["phase"] || "around") in ["before", "around"]))
  end

  def lifecycle(_access, _link), do: {[], []}

  # The callbacks of a class that the lifecycle names, at its events.
  defp callbacks(access, id, events) do
    case access.element.(id) do
      %Element{type: "unit", key: key} when is_map_key(events, key) ->
        access |> resolve(id) |> Enum.filter(&at?(&1, events[key]))

      _ ->
        []
    end
  end

  defp at?(link, events), do: Enum.any?(Aspect.events(link), &(&1 in events))

  @doc """
  The stage of an `intercepts` link (see the specification): its `stage`,
  or without one `dispatch` for `mechanism: pipeline` and `invocation`
  otherwise.
  """
  @spec stage(Link.t()) :: String.t()

  def stage(%Link{attributes: a}) do
    cond do
      Map.has_key?(@stages, a["stage"]) -> a["stage"]
      a["mechanism"] == "pipeline" -> "dispatch"
      true -> "invocation"
    end
  end

  @doc """
  `intercepts` links from the outside in, as they run round a place: by
  stage (`stage/1`), then by `order` (links without one last), then by
  the id of the code that runs, then by `SdmapSdk.Link.sort_key/1`.
  """
  @spec outside_in([Link.t()]) :: [Link.t()]
  def outside_in(links) do
    links
    |> Enum.uniq()
    |> Enum.sort_by(&{rank(&1), Link.sort_key(&1)})
  end

  defp rank(link) do
    order = link.attributes["order"]
    {@stages[stage(link)], if(is_integer(order), do: {0, order}, else: {1, 0})}
  end

  @typedoc "Whether something runs: surely, possibly or never."
  @type runs :: :always | :possible | :never

  @doc """
  Whether the code of each of the `links` that apply at one place runs
  there, from the outside in, and whether the place itself does (rule 7 of
  the specification's "Following a chain"): what is behind code that does
  not always proceed (`proceeds`) may not run. Code with `heuristic`, and
  code that runs only on a failure, may run.
  """
  @spec runs([Link.t()]) :: {[{Link.t(), runs()}], runs()}
  def runs(links) do
    ranks = links |> outside_in() |> Enum.chunk_by(&rank/1)

    # Whether code further inside always throws, before the place.
    {ranks, _throws?} =
      ranks
      |> Enum.reverse()
      |> Enum.map_reduce(false, fn links, inside? ->
        {{links, inside?}, inside? or Enum.any?(links, &throws?/1)}
      end)

    {runs, place} =
      ranks
      |> Enum.reverse()
      |> Enum.map_reduce(:always, &runs_in/2)

    {Enum.concat(runs), place}
  end

  # The same for the links of one rank, behind what decides `outer`;
  # `throws?` tells whether code further inside always throws.
  defp runs_in({links, throws?}, outer) do
    goes_on = for l <- links, do: goes_on(l, weakest([outer, certainty(l)]))
    skipping = Enum.count(goes_on, &(&1 != :always))

    runs =
      for {l, own} <- Enum.zip(links, goes_on) do
        # Either of two of the same rank may be the outer one.
        beside? = skipping > if(own == :always, do: 0, else: 1)
        past? = throws? and l.attributes["phase"] == "after_returning"
        unsure = if beside? or past?, do: :possible, else: :always
        {l, weakest([outer, certainty(l), unsure])}
      end

    {runs, weakest([outer | goes_on])}
  end

  defp certainty(%Link{attributes: a}),
    do: if(a["heuristic"] || a["phase"] == "after_throwing", do: :possible, else: :always)

  # Whether what is inside runs, as far as code that runs `runs` decides.
  defp goes_on(%Link{attributes: %{"proceeds" => "never"}}, :always), do: :never
  defp goes_on(%Link{attributes: %{"proceeds" => _}}, _runs), do: :possible
  defp goes_on(_link, _runs), do: :always

  defp throws?(%Link{attributes: a}), do: a["phase"] == "before" and a["proceeds"] == "never"

  defp weakest(outcomes),
    do: Enum.find([:never, :possible], :always, &(&1 in outcomes))

  @doc """
  Whether a call passes an `intercepts` link: a call from code of the
  class `caller_class` to a method of the class `callee_class`. A call
  within one class does not pass a proxy (`mechanism: proxy`); `nil`
  stands for an unknown class, such as a call from outside the map. This is
  what the classes tell; where the map shows the object of the call, that
  decides (see "Calls that pass a proxy" in the specification).
  """
  @spec passes?(Link.t(), String.t() | nil, String.t() | nil) :: boolean()
  def passes?(%Link{attributes: %{"mechanism" => "proxy"}}, class, class) when class != nil,
    do: false

  def passes?(%Link{}, _caller_class, _callee_class), do: true

  ## Walking

  defp methods_in(index, id), do: walk([id], index, %{}, [])

  defp walk([], _index, _seen, acc), do: acc

  defp walk([id | rest], index, seen, acc) do
    if Map.has_key?(seen, id) do
      walk(rest, index, seen, acc)
    else
      seen = Map.put(seen, id, true)
      next = Map.get(index.children, id, []) ++ Map.get(index.represents, id, [])
      acc = if match?(%{type: "function"}, index.by_id[id]), do: [id | acc], else: acc
      walk(next ++ rest, index, seen, acc)
    end
  end

  defp in_scope?(_index, _method, nil), do: true

  defp in_scope?(index, method, scope) when is_map(scope) do
    represented_by = scope["represented_by"]
    methods = scope["methods"]

    narrows?(scope) and
      (represented_by == nil or represented?(index, method, represented_by)) and
      (methods == nil or counts?(index.by_id[method], methods))
  end

  defp in_scope?(_index, _method, _scope), do: false

  # Whether a scope names something that this version knows.
  defp narrows?(scope),
    do: Enum.any?(["represented_by", "methods", "objects"], &(scope[&1] != nil))

  defp represented?(index, method, wanted) when map_size(wanted) > 0 do
    case index.by_id[method] do
      %{parent: class} when class != nil ->
        index.represented_by
        |> Map.get(class, [])
        |> Enum.any?(&matches?(index.by_id[&1], wanted))

      _ ->
        false
    end
  end

  defp represented?(_index, _method, _wanted), do: false

  @doc """
  Whether a method counts under the rules of `scope.methods`: its
  `access` has none of `access_none` and, if given, one of `access_any`;
  with `initializers: false` it is no constructor or static initializer.
  """
  @spec counts?(Element.t(), map()) :: boolean()
  def counts?(%Element{type: "function"} = method, rules) when is_map(rules) do
    access = method.attributes["access"]

    rules != %{} and
      not (rules["initializers"] == false and initializer?(method)) and
      none?(access, rules["access_none"]) and
      any?(access, rules["access_any"])
  end

  def counts?(_element, _rules), do: false

  defp none?(_access, nil), do: true
  defp none?(nil, _values), do: true
  defp none?(access, values), do: not Enum.any?(values, &(&1 in access))

  defp any?(_access, nil), do: true
  defp any?(nil, _values), do: false
  defp any?(access, values), do: Enum.any?(values, &(&1 in access))

  # A constructor or static initializer: for Java, `<init>` or `<clinit>`.
  defp initializer?(%Element{key: key}) do
    case String.split(key, "#", parts: 2) do
      [_, "<init>" <> _] -> true
      [_, "<clinit>" <> _] -> true
      _ -> false
    end
  end

  defp matches?(%Element{type: "component", attributes: a}, wanted),
    do: Enum.all?(wanted, fn {k, v} -> a[k] == v end)

  defp matches?(_element, _wanted), do: false

  defp objects?(%Link{attributes: %{"mechanism" => "callback"}}, %Element{type: "unit"}),
    do: true

  defp objects?(_link, _element), do: false

  defp contract?(%Element{type: type}), do: type in @contracts
  defp contract?(_), do: false

  defp add(map, key, value), do: Map.update(map, key, [value], &[value | &1])

  defp sort_links(map), do: Map.new(map, fn {k, ls} -> {k, outside_in(ls)} end)
end
